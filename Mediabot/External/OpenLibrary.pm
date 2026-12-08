package Mediabot::External::OpenLibrary;

use strict;
use warnings;
use utf8;
use feature 'fc';
use HTML::Entities qw(decode_entities);
use JSON::MaybeXS qw(decode_json);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC sleep);
use Unicode::Normalize qw(NFC);
use Mediabot::AsyncWorker ();
use Mediabot::External::SearchCommand qw(_query);
use Mediabot::External::URLCodec qw(_uri_escape_bytes);
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use Mediabot::IRC::TextBudget qw(truncate_utf8);

my $endpoint = 'https://openlibrary.org/search.json';
my $cache_limit = 64;

sub _text {
    my ($value, $limit) = @_;
    return unless defined($value) && !ref($value);
    $value =~ s/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/ /g;
    $value =~ s/\s+/ /g;
    $value =~ s/\A | \z//g;
    return unless length $value;
    return defined($limit) ? truncate_utf8($value, $limit) : $value;
}

sub _title_key {
    my ($title) = @_;
    $title = _text($title) // '';
    $title =~ tr/\x{2018}\x{2019}/'/;
    return NFC(fc(NFC($title)));
}

sub _book {
    my ($record) = @_;
    return unless ref($record) eq 'HASH' && defined($record->{key}) && !ref($record->{key})
        && $record->{key} =~ m{\A(?:/works/)?(OL[1-9][0-9]{0,14}W)\z};
    my $id = $1;
    my $title = _text($record->{title}, 110);
    return unless defined $title;
    my @authors;
    if (ref($record->{author_name}) eq 'ARRAY') {
        for my $value (@{$record->{author_name}}) {
            my $name = _text($value, 50);
            next unless defined $name;
            push @authors, $name;
            last if @authors == 2;
        }
    }
    my $year = $record->{first_publish_year};
    $year = undef unless defined($year) && !ref($year) && $year =~ /\A[1-9][0-9]{0,3}\z/
        && $year <= (gmtime())[5] + 1901;
    my $book = { title => $title, authors => \@authors, year => $year, id => $id };
    for my $field (qw(number_of_pages_median edition_count)) {
        my $count = $record->{$field};
        $book->{$field} = $count if defined($count) && !ref($count) && $count =~ /\A[1-9][0-9]{0,5}\z/;
    }
    return $book;
}

sub _json {
    my ($http, $url) = @_;
    my $response = $http->get($url);
    return unless $response->{success};
    return eval { decode_json($response->{content}) };
}

sub _search {
    my ($http, $title, $lang) = @_;
    my $data = _json($http, $endpoint . '?title=' . _uri_escape_bytes($title)
        . "&lang=$lang&fields=key,title,author_name,first_publish_year,edition_count,number_of_pages_median&limit=5");
    return unless ref($data) eq 'HASH' && ref($data->{docs}) eq 'ARRAY';
    my $wanted_title = _title_key($title);
    my $first_book;
    for my $record (@{$data->{docs}}) {
        my $book = _book($record);
        next unless $book;
        # Match the complete provider title before IRC truncation.
        return $book if _title_key($record->{title}) eq $wanted_title;
        $first_book //= $book;
    }
    return $first_book if $first_book;
    my $count = $data->{numFound} // $data->{num_found} // '';
    return { empty => 1 } if !@{$data->{docs}} && !ref($count) && "$count" eq '0';
    return;
}

sub _details {
    my ($http, $id) = @_;
    my $work = _json($http, "https://openlibrary.org/works/$id.json");
    return unless ref($work) eq 'HASH' && defined($work->{key}) && !ref($work->{key})
        && $work->{key} eq "/works/$id";

    my $summary = $work->{description};
    $summary = $summary->{value} if ref($summary) eq 'HASH';
    if (defined($summary) && !ref($summary)) {
        $summary = decode_entities($summary);
        # Preserve text boundaries when block markup is flattened for IRC.
        $summary =~ s{<(?=/?(?:p|div|br|hr|li|ul|ol|dl|dt|dd|h[1-6]|blockquote|pre)[\s/>])[^<>]{1,150}>}{ }gi;
        $summary =~ s{<[^<>]{1,150}>}{}g;
        $summary =~ s{\[([^\]\r\n]{1,150})\]\(https?://[^\s()]+\)}{$1}ig;
        $summary =~ s{https?://\S+}{}ig;
        $summary =~ s/[`*_]//g;
        $summary = _text($summary, 190);
        my @words = split / /, $summary // '';
        $summary = join(' ', @words[0 .. 23]) . '…' if @words > 24;
    } else {
        $summary = undef;
    }

    my (@subjects, %seen);
    if (ref($work->{subjects}) eq 'ARRAY') {
        for my $item (@{$work->{subjects}}) {
            my $subject = _text($item, 37);
            next unless defined($subject) && $subject !~ /\A(?:accessible book|in library|protected daisy)\z/i;
            next if $seen{fc($subject)}++;
            push @subjects, $subject;
            last if @subjects == 3;
        }
    }
    return { summary => $summary, subjects => \@subjects };
}

sub _lookup {
    my ($title, $lang, $agent, $want_details, $previous) = @_;
    require Mediabot::External;
    my $http = Mediabot::External::_make_http(
        agent => $agent, timeout => 6, max_size => $want_details ? 65_536 : 16_384,
        max_redirect => 0, verify_SSL => 1,
    );
    my $book = $previous ? { %$previous } : _search($http, $title, $lang);
    return $book unless $want_details && $book && !$book->{empty};

    # Avoid back-to-back requests on the provider's anonymous 1 request/sec limit.
    sleep(1.1) unless $previous;
    my $details = eval { _details($http, $book->{id}) };
    $book->{details} = $details if $details;
    return $book;
}

sub _reply {
    my ($ctx, $lang, $book, $want_details, $binding) = @_;
    return $ctx->reply($lang eq 'fr' ? 'Open Library est temporairement indisponible.'
                                  : 'Open Library is temporarily unavailable.') unless $book;
    return $ctx->reply($lang eq 'fr' ? 'Aucun livre trouvé dans Open Library.'
                                  : 'No book found in Open Library.') if $book->{empty};

    my @parts = ("📚 $book->{title}");
    push @parts, join(', ', @{$book->{authors}}) if @{$book->{authors}};
    push @parts, $book->{year} if defined($book->{year});
    if (my $pages = $book->{number_of_pages_median}) {
        push @parts, $lang eq 'fr' ? "$pages p. (médiane)" : "$pages pp. (median)";
    }
    if (my $editions = $book->{edition_count}) {
        my $label = $lang eq 'fr' ? 'édition' : 'edition';
        $label .= 's' if $editions > 1;
        push @parts, "$editions $label";
    }
    push @parts, "https://openlibrary.org/works/$book->{id}";
    my $sent = $ctx->reply(join ' · ', @parts);
    return $sent unless $want_details && delivery_context_current($ctx->bot, $binding);

    my $details = $book->{details};
    return $ctx->reply($lang eq 'fr' ? 'Détails Open Library temporairement indisponibles.'
                                  : 'Open Library details are temporarily unavailable.') unless $details;
    my @extra;
    if (defined $details->{summary}) {
        push @extra, ($lang eq 'fr' ? 'Extrait du résumé : ' : 'Summary excerpt: ') . $details->{summary};
    }
    if (@{$details->{subjects}}) {
        push @extra, ($lang eq 'fr' ? 'Sujets : ' : 'Subjects: ') . join(', ', @{$details->{subjects}});
    }
    push @extra, $lang eq 'fr' ? 'Aucun résumé ni sujet renseigné dans le catalogue.'
        : 'The catalog has no summary or subjects.' unless @extra;
    return $ctx->reply(join ' · ', @extra);
}

sub _remember {
    my ($cache, $key, $book, $now) = @_;
    if (!exists($cache->{$key}) && keys(%$cache) >= $cache_limit) {
        my ($oldest) = sort { $cache->{$a}{stored} <=> $cache->{$b}{stored} || $a cmp $b } keys %$cache;
        delete $cache->{$oldest};
    }
    $cache->{$key} = { stored => $now, expires => $now + ($book->{empty} ? 120 : 900), book => $book };
}

sub dispatch_ctx {
    my ($ctx) = @_;
    my $channel = $ctx->channel;
    return unless defined($channel) && $channel =~ /\A#[^\s,:\x00-\x1f\x7f]{1,79}\z/;
    my $lang = ($ctx->command // '') eq 'book' ? 'en' : 'fr';
    my $title = NFC(_query($ctx->args) // '');
    my $want_details = $title =~ s/\A(?:détails|details)(?: |\z)//i;
    return $ctx->reply_private($lang eq 'fr' ? 'Syntaxe : !livre [détails] <titre>' : 'Usage: !book [details] <title>')
        unless length($title) && $title !~ /[\p{Cc}\p{Cf}]/;

    my $bot = $ctx->bot;
    my $state = $bot->{_open_library} //= { cache => {} };
    my $cache = $state->{cache};
    my $key = "$lang\0" . _title_key($title);
    my $now = clock_gettime(CLOCK_MONOTONIC);
    my $binding = capture_delivery_context($bot, $channel);
    my $previous;
    if (my $cached = $cache->{$key}) {
        if ($now < $cached->{expires}) {
            $previous = $cached->{book};
            return _reply($ctx, $lang, $previous, $want_details, $binding)
                if !$want_details || $previous->{empty} || $previous->{details};
        } else {
            delete $cache->{$key};
        }
    }

    my $contact = eval { $bot->{conf}->get('openlibrary.CONTACT_EMAIL') } // '';
    my $identified = !ref($contact) && length($contact) <= 120
        && $contact =~ /\A[A-Za-z0-9_.+%-]+\@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\z/;
    my $interval = $identified ? 10 : 60;
    if ($state->{pending} || (defined($state->{last_request}) && $now - $state->{last_request} < $interval)) {
        return $ctx->reply_private($lang eq 'fr' ? 'Open Library : réessaie un peu plus tard.'
                                               : 'Open Library: try again in a moment.');
    }
    my $loop = eval { $bot->getLoop } || $bot->{loop};
    return _reply($ctx, $lang, $previous, $want_details, $binding) unless $loop;
    my $agent = 'Mediabot-OpenLibrary/1.0 (+https://github.com/teuk/mediabot_v3)';
    $agent .= " ($contact)" if $identified;

    $state->{pending} = 1;
    $state->{last_request} = $now;
    my $finished = 0;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        delete $state->{pending};
        my $finished_at = clock_gettime(CLOCK_MONOTONIC);
        $state->{last_request} = $finished_at;
        my $book = $result->{ok} ? $result->{value} : $previous;
        _remember($cache, $key, $book, $finished_at) if $book && (!$previous || $book->{details});
        return unless delivery_context_current($bot, $binding);
        _reply($ctx, $lang, $book, $want_details, $binding);
    };
    my $worker = eval { Mediabot::AsyncWorker->start(
        loop => $loop, label => 'open-library', timeout => $want_details ? 16 : 8, term_grace => 0.2, max_output => 4096,
        child => sub {
            eval { $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh} };
            eval { $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db} && $bot->{db}{dbh} };
            return _lookup($title, $lang, $agent, $want_details, $previous);
        },
        on_done => $done,
    ) };
    $done->({ ok => 0 }) unless $worker;
    return 1;
}

1;
