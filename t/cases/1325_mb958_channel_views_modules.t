# MB958: exercise the native public read views in three clean load orders.
use strict;
use warnings;
use IPC::Open3 ();
use Symbol ();

return sub {
    my ($assert) = @_;
    my (@probe_codes, @probe_orders);
    for my $order (
        [qw(Stats::Radar Diagnostics::Commands UserCommands)],
        [qw(Diagnostics::Commands Stats::Radar UserCommands)],
        [qw(UserCommands Stats::Radar Diagnostics::Commands)],
    ) {
        my $code="require Mediabot::$order->[0];\n";
        $code .= q{die 'domain eagerly loaded facade' if $INC{'Mediabot/UserCommands.pm'};}
            if $order->[0] ne 'UserCommands';
        $code .= join('',map {"require Mediabot::$_;\n"} @$order[1..$#$order]);
        $code .= q{
            use utf8;
            require Scalar::Util;
            require Mediabot::Mediabot;
            require Mediabot::Context;
            for my $pair ([mbRadar_ctx=>'Stats::Radar'],[mbFeatures_ctx=>'Diagnostics::Commands'],
                          [mbObservatory_ctx=>'Diagnostics::Commands']) {
                my ($name,$owner)=@$pair;
                my $native="Mediabot::$owner"->can($name);
                for my $api ('Mediabot::UserCommands','Mediabot') {
                    my $alias=$api->can($name);
                    die "missing legacy alias $name" unless $native && $alias
                        && Scalar::Util::refaddr($native)==Scalar::Util::refaddr($alias);
                }
            }
            for my $name(qw(_mbFeatures_chanset_state _mbObservatory_uptime _mbObservatory_energy_label)) {
                die "missing helper alias $name" unless Scalar::Util::refaddr(Mediabot::UserCommands->can($name))
                    ==Scalar::Util::refaddr(Mediabot::Diagnostics::Commands->can($name));
            }
            my (@out,@sql,@bind,@chansets,@metrics);
            my $fail_prepare=0;
            my $empty_history=0;
            no warnings 'redefine';
            local *Mediabot::UserCommands::botPrivmsg=sub {push @out,['message',$_[1],$_[2]];1};
            local *Mediabot::UserCommands::botNotice=sub {push @out,['notice',$_[1],$_[2]];1};
            local *Mediabot::UserCommands::_fmt_n=sub {'n('.$_[0].')'};
            local *Mediabot::Helpers::getIdChansetList=sub {$_[1] eq 'Games'?undef:$_[1]};
            local *Mediabot::Helpers::getIdChannelSet=sub {push @chansets,[@_[1..$#_]];$_[2] eq 'UrlTitle'};
            local *MB958Cold::DB::prepare=sub {
                my ($self,$query)=@_;push @sql,$query;
                return undef if $fail_prepare;
                die 'view introduced non-read SQL' unless $query=~/\A\s*SELECT\b/;
                die 'history event filter lost' unless $query=~/event_type IN \('public','action'\)/;
                my $rows=$query=~/DATE\(cl.ts\)/
                    ? ($empty_history ? [] : [
                        {d=>'2026-10-20',c=>4,today=>'2026-10-21'},
                        {d=>'2026-10-21',c=>11,today=>'2026-10-21'}])
                    : [{msgs=>41,nicks=>3}];
                return bless {rows=>$rows},'MB958Cold::STH';
            };
            local *MB958Cold::STH::execute=sub {shift;push @bind,[@_];1};
            local *MB958Cold::STH::fetchrow_hashref=sub {shift @{$_[0]{rows}}};
            local *MB958Cold::STH::finish=sub {1};
            local *MB958Cold::STH::err=sub {0};
            local *MB958Cold::Conf::get=sub {'off'};
            local *MB958Cold::Metrics::inc=sub {shift;push @metrics,[@_]};
            my $bot=bless {dbh=>bless({},'MB958Cold::DB'),conf=>bless({},'MB958Cold::Conf'),
                          metrics=>bless({},'MB958Cold::Metrics')},'Mediabot';
            my $call=sub {
                my ($name,$channel,@args)=@_;
                my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'Émilie',channel=>$channel,args=>\@args);
                return Mediabot::UserCommands->can($name)->($ctx);
            };
            for my $name(qw(mbRadar_ctx mbFeatures_ctx mbObservatory_ctx)) {
                @out=();$call->($name,undef);
                die 'private command performed work' if @sql || @chansets || @metrics;
                die 'private syntax route changed' unless @out==1 && $out[0][0] eq 'notice'
                    && $out[0][1] eq 'Émilie' && $out[0][2]=~/Syntax:/;
            }
            @out=();$call->('mbFeatures_ctx','#one');
            die 'capabilities leaked or route changed' unless @out==8
                && !grep {$_->[0] ne 'notice' || $_->[1] ne 'Émilie'} @out;
            die 'capabilities introduced SQL' if @sql;
            die 'legacy Games default lost' unless grep {$_->[2]=~/games: on \(legacy default\)/} @out;
            die 'capabilities wrong channel' if grep {$_->[0] ne '#one'} @chansets;
            @out=();@chansets=();$call->('mbObservatory_ctx','#two');
            die 'observatory output changed' unless @out==2
                && !grep {$_->[0] ne 'message' || $_->[1] ne '#two'} @out;
            die 'formatter hook no longer late bound' unless $out[1][2]=~/n\(41\) msg\(s\) \/ n\(3\) nick\(s\)/;
            die 'energy or scope changed' unless $out[1][2]=~/energy lively/
                && $bind[-1][0] eq '#two' && !grep {$_->[0] ne '#two'} @chansets;
            die 'metric scope changed' unless $metrics[0][0] eq 'mediabot_observatory_total'
                && $metrics[0][1]{channel} eq '#two';
            $fail_prepare=1;@out=();$call->('mbObservatory_ctx','#empty');
            die 'failed query fabricated activity' unless @out==2 && $out[1][2]=~/last hour: unavailable/
                && $out[1][2]!~/energy|msg\(s\)/;
            $fail_prepare=0;
            {
                local *MB958Cold::STH::err=sub {1};
                @out=();$call->('mbObservatory_ctx','#partial');
                die 'partial counts accepted' unless $out[1][2]=~/last hour: unavailable/;
            }
            {
                local *MB958Cold::Owner::ensure_connected=sub {$_[0]{current}};
                local $bot->{db}=bless {},'MB958Cold::Owner';
                @out=();@sql=();$call->('mbObservatory_ctx','#offline');
                die 'stale handle used' unless !@sql && $out[1][2]=~/last hour: unavailable/;
                $bot->{db}{current}=$bot->{dbh};
                local $bot->{dbh}=undef;
                local *MB958Cold::STH::fetchrow_hashref=sub {{msgs=>0,nicks=>0}};
                @out=();$call->('mbObservatory_ctx','#quiet');
                die 'confirmed zero is not silent' unless $out[1][2]=~/n\(0\) msg\(s\).*energy silent/;
            }
            $fail_prepare=0;@out=();$call->('mbRadar_ctx','#history','999d');
            # Thirty calendar dates start 29 days before CURDATE and end at
            # the current database time. Keep channel and day binds unchanged.
            die 'history window is not capped' unless $sql[-1]=~/CURDATE\(\) - INTERVAL \? DAY/
                && $sql[-1]=~/cl\.ts <= NOW\(\)/
                && $bind[-1][0] eq '#history' && $bind[-1][1]==29;
            die 'history route or formatter changed' unless @out==3
                && !grep {$_->[0] ne 'message' || $_->[1] ne '#history'} @out;
            die 'history total changed' unless $out[1][2]=~/total n\(15\) msgs/;
            @out=();$call->('mbRadar_ctx','#history','0d');
            die 'minimum history window lost' unless $bind[-1][0] eq '#history'
                && $bind[-1][1]==0 && $out[0][2]=~/last 1d/;
            $fail_prepare=1;@out=();$call->('mbRadar_ctx','#empty','0d');
            die 'history failure is not reported privately' unless @out==1
                && $out[0][0] eq 'notice' && $out[0][1] eq 'Émilie' && $out[0][2] eq 'Database error.';
            $fail_prepare=0;$empty_history=1;@out=();$call->('mbRadar_ctx','#empty','0d');
            die 'history empty fallback changed' unless @out==1 && $out[0][2]=~/no data in last 1d/;
            # MB1332: replay both views through native/facade/registry routes.
            $bot->{command_registry}=Mediabot::CommandRegistry->new();
            $bot->_register_builtin_command_catalogue();
            $fail_prepare=0;
            for my $route (qw(Mediabot::Diagnostics::Commands Mediabot::UserCommands Mediabot registry)) {
                for my $command (qw(features capabilities caps observatory obs)) {
                    next if $route ne 'registry' && $command =~ /^(?:capabilities|caps|obs)$/;
                    my $features=$command =~ /^(?:features|capabilities|caps)$/;
                    my $name=$features?'mbFeatures_ctx':'mbObservatory_ctx';
                    for my $channel ('#scope','&scope','!ABCDEscope','+scope',undef,'','Reader') {
                        @out=();@sql=();@bind=();@chansets=();@metrics=();
                        my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'Émilie',channel=>$channel,
                            command=>$command,args=>[]);
                        my $handler=$route eq 'registry'
                            ? $bot->command_registry->handler_for($command,'public')
                            : $route->can($name);
                        die "missing $route $command" unless $handler;
                        $handler->($ctx);
                        if (!defined($channel) || $channel eq '' || $channel eq 'Reader') {
                            die "private view did work: $route $command" if @sql || @chansets || @metrics;
                            die 'private view response changed' unless @out==1 && $out[0][0] eq 'notice'
                                && $out[0][1] eq 'Émilie' && $out[0][2]=~/Syntax:/;
                            next;
                        }
                        die "view rejected channel: $route $command $channel" unless @out==($features?8:2);
                        die 'view target changed' if grep {$_->[0] ne ($features?'notice':'message')
                            || $_->[1] ne ($features?'Émilie':$channel)} @out;
                        die 'view heading lost channel' unless index($out[0][2],$channel)>=0;
                        die 'chanset scope lost' unless @chansets && !grep {$_->[0] ne $channel} @chansets;
                        if ($features) {
                            die 'features introduced SQL or metrics' if @sql || @metrics;
                            die 'features lost legacy games' unless $out[2][2]=~/games: on \(legacy default\)/;
                        } else {
                            die 'observatory query scope lost' unless @sql==1 && @bind==1
                                && @{$bind[0]}==1 && $bind[0][0] eq $channel
                                && $sql[0]=~/WHERE c.name = \?/;
                            die 'observatory activity changed' unless $out[1][2]=~/n\(41\) msg\(s\) \/ n\(3\) nick\(s\)/
                                && $out[1][2]=~/energy lively/;
                            die 'observatory metric scope lost' unless @metrics==1
                                && $metrics[0][0] eq 'mediabot_observatory_total'
                                && $metrics[0][1]{channel} eq $channel;
                        }
                    }
                }
            }
            print 'checked';
        };
        push @probe_codes, $code;
        push @probe_orders, $order;
    }
    require ColdProbeBatch;
    my $probe_results = ColdProbeBatch::run_perl_probes(\@probe_codes);
    for my $index (0 .. $#probe_orders) {
        my $order = $probe_orders[$index];
        my ($stdout, $stderr, $status) = @{$probe_results->[$index]}{qw(stdout stderr status)};
        $assert->is($status,0,"MB958 load order @$order: $stderr");
        $assert->is($stdout,'checked','real views preserve read scope, output routes and late formatter hooks');
    }
};
