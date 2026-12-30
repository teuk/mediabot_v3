package Mediabot::Help::Catalogue;

use strict;
use warnings;
use utf8;

sub catalogue_text {
    return <<'MEDIABOT_INTERNAL_HELP';
access|access [#channel] <handle|=nick>|public|Show channel level, automode and greeting for an account or IRC nick. Include #channel in private messages.
act|act #channel <text>|operator+|Send an IRC action to a channel through the bot.
add|add #channel <nick> <level>|channel admin|Add or update a user access level on a channel.
addbadword|addbadword #channel <word>|channel admin|Add a badword filter entry for a channel.
addcatcmd|addcatcmd <category>|authorized|Create a PUBLIC_COMMANDS category.
addchan|addchan #channel|admin|Add a channel to the bot configuration.
addcmd|addcmd <command> <message|action> <category> <text>|admin|Create a Unicode dynamic command; cmdvars lists template variables.
addhost|addhost <nick> <hostmask>|admin|Add a hostmask to a known user.
addresponder|addresponder <trigger> <response>|admin|Add an automatic responder.
addtimer|addtimer <name> <seconds> <command>|admin|Add a bot timer.
adduser|adduser <handle> [-n] <hostmask> [level]|admin|Create a bot user.
useradd|useradd <handle> [-n] <hostmask> [level]|admin|Legacy alias for adduser.
antifloodset|antifloodset #channel <key> <value>|channel admin|Adjust anti-flood settings for a channel.
auth|auth|public|Check or refresh your authentication status.
ban|ban #channel <mask|nick> [duration]|operator+|Ban a mask or nick on a channel.
bans|bans #channel|operator+|List known bans for a channel.
birthdate|birthdate [nick]|public|Display a stored user birthdate.
birthday|birthday [nick]|public|Display birthday information.
chaninfo|chaninfo #channel|public|Show information about a bot channel.
chanlist|chanlist|public|List channels known by the bot.
channels|channels|public|Alias for chanlist.
channellist|channellist|public|Alias for chanlist.
chanset|chanset #channel <setting> <value>|channel admin|Change a channel setting; profile show/quiet/balanced/animated/restore requires Master+.
chanstatlines|chanstatlines #channel|public|Show channel line/statistics information.
chcatcmd|chcatcmd <new_category> <command>|admin|Move a dynamic command to another category.
checkhost|checkhost <hostmask>|admin|Search users matching a hostmask.
checkhostchan|checkhostchan #channel <hostmask>|admin|Search channel users matching a hostmask.
checknick|checknick <nick>|admin|Search known hostmasks for a nick.
chowncmd|chowncmd <command> <username>|master|Change the owner of a dynamic PUBLIC_COMMANDS command, including system-owned commands.
colors|colors|public|Display IRC color information.
countcmd|countcmd|authorized|Count dynamic PUBLIC_COMMANDS entries.
cstat|cstat #channel|public|Show channel statistics.
date|date [timezone|user]|public|Display the current date/time for a timezone or user.
debug|debug <level>|master|Change or display debug verbosity.
del|del #channel <nick>|channel admin|Remove a user from channel access.
delresponder|delresponder <trigger>|admin|Remove an automatic responder.
deluser|deluser <nick>|admin|Delete a bot user.
deop|deop #channel [nick]|operator+|Remove operator status on a channel.
devoice|devoice #channel [nick]|operator+|Remove voice status on a channel.
die|die [reason]|master|Ask the bot to quit.
dump|dump|master|Dump internal debug information.
echo|echo <text>|admin|Echo text for debugging.
exec|exec <command>|master|Execute a shell command. Dangerous and admin-only.
f|f <player>|public|Display Fortnite stats when configured.
greet|greet [text]|public|Show or set a greeting.
hailo_chatter|hailo_chatter [on|off]|admin|Control Hailo chatter behavior.
hailo_ignore|hailo_ignore <nick>|admin|Ignore a nick for Hailo learning or replies.
hailo|hailo help / braininfo #channel / edits #channel / check #channel mode text / savebrain #channel|admin|Inspect Hailo policy, brain and private edit counters; save requires Owner.
hailo_status|hailo_status [#channel]|admin|Show channel-specific Hailo brain counters.
hailo_unignore|hailo_unignore <nick>|admin|Remove a nick from the Hailo ignore list.
help|help [#channel|command|docs|search <term>|level <level>]|public|Show command lists, search internal help, or documentation pointers.
commands|commands|public|Alias for help commands.
holdcmd|holdcmd <command> [on|off|toggle]|admin|Hold (on), reactivate (off) or toggle a dynamic command; default on.
ident|ident <login> <password>|private|Legacy/private authentication helper.
ignore|ignore <nick|mask>|admin|Add an ignore entry.
ignores|ignores|admin|List ignore entries.
invite|invite #channel <nick>|operator+|Invite a nick to a channel.
join|join #channel|admin|Make the bot join a channel.
kb|kb #channel <nick> [reason]|operator+|Alias for kickban.
kick|kick #channel <nick> [reason]|operator+|Kick a user from a channel.
kickban|kickban #channel <nick> [reason]|operator+|Kick and ban a user from a channel.
lastcmd|lastcmd [limit]|authorized|Show recently used dynamic commands.
lastma|lastma [1-10]|owner|Show recent MetaAI decisions on this instance by private NOTICE, newest first (default 1).
lastcom|lastcom [nick]|public|Show recent command usage.
leet|leet <text>|public|Convert text to leetspeak.
listeners|listeners|public|Show Icecast listener counts.
login|login <user> <password>|private|Authenticate with the bot.
logout|logout|private|Logout from the bot.
lumiere|lumiere <city[,CC]> [| <city[,CC]>]|public|Local sunrise, sunset and daylight comparison in French. See daylight for English.
daylight|daylight <city[,CC]> [| <city[,CC]>]|public|Local sunrise, sunset and daylight comparison in English.
meteo|meteo <city> / meteo previsions <city[,CC]> [| <city[,CC]>]|public|Current conditions or two-day forecasts in French on +Weather channels.
modcmd|modcmd <command> <message|action> <category> <text>|admin|Modify a validated dynamic template; owner or Master+ required.
modinfo|modinfo <nick>|admin|Show moderation information about a user.
moduser|moduser <nick> <field> <value>|admin|Modify a bot user.
mp3|mp3 <query>|public|Search or display MP3/radio related information.
play|play <artist title or YouTube URL>|public|Request a track on a +Radio channel. Other uses remain Master-only.
rplay|rplay <artist or title>|public|Request a random catalogue track on a +Radio channel.
radioqueue|radioqueue|public|On +Radio, show current and three waiting tracks, with a bounded public/NOTICE budget. Outside +Radio, local Master-only control.
queue|queue|public|On +Radio, alias for the shared radioqueue with the same public/NOTICE budget.
radiocheck|radiocheck|public|Check local radio cache, yt-dlp, cookies, Liquidsoap, and Icecast configuration. Master-only.
radiocache|radiocache|public|Show MP3 cache database/file consistency summary. Master-only.
radiocacheprune|radiocacheprune [confirm]|public|Dry-run or delete MP3 cache rows whose files are missing. Master-only.
radiodlstatus|radiodlstatus|public|Show current non-blocking yt-dlp download status. Master-only.
radiodlcancel|radiodlcancel|public|Cancel the current non-blocking yt-dlp download. Master-only.
radiopush|radiopush <absolute-mp3-path>|public|Push a local MP3 file into the Liquidsoap Mediabot queue. Master-only.
radioimport|radioimport <absolute-mp3-path> [artist - title]|public|Index a local MP3 file into the radio cache. Master-only.
radioimportdir|radioimportdir [directory]|public|Index all readable MP3 files from a local directory into the radio cache. Master-only.
radioskip|radioskip|public|Skip the current Liquidsoap queue item. Master-only.
radioflush|radioflush|public|Flush the Liquidsoap queue and skip. Master-only.
msg|msg <nick|#channel> <text>|admin|Send a message through the bot.
mvcmd|mvcmd <old> <new>|authorized|Rename a dynamic PUBLIC_COMMANDS command.
nextsong|nextsong|Administrator|On +Radio, skip the current track and announce the new queue/global-playlist track.
deltrack|deltrack <id_mp3>|Master|On +Radio, remove and block a central catalogue track. Existing playback is not interrupted.
nick|nick <newnick>|admin|Change the bot nickname.
nicklist|nicklist #channel|public|List nicks currently known on a channel.
op|op #channel [nick]|operator+|Give operator status on a channel.
owncmd|owncmd [nick]|authorized|List dynamic commands owned by a user.
part|part #channel [reason]|admin|Make the bot leave a channel.
ping|ping|public|Reply POng with the local IRC response preparation time in seconds, including AntiFlood waiting.
pass|pass <newpass>|pass <oldpass> <newpass>|private|Set first password, or change existing password with old password verification.
popcmd|popcmd|authorized|Show popular dynamic commands.
purge|purge #channel|admin|Purge or reset channel runtime information.
q|q [nick|search]|public|Display a quote.
randomquote|randomquote [#channel] [status|every 60m|default]|public|Inspect or set the automatic quote frequency; Administrator or target channel level 450.
qlog|qlog #channel <query>|admin|Search channel logs.
radiomounts|radiomounts|public|List Icecast mounts.
radiostatus|radiostatus|public|Show Icecast status.
register|register <owner> <password>|private|Register the first owner account.
rehash|rehash|master|Reload bot configuration.
rembadword|rembadword #channel <word>|channel admin|Remove a badword filter entry.
remcmd|remcmd <command>|authorized|Remove a dynamic PUBLIC_COMMANDS command.
remtimer|remtimer <name>|admin|Remove a bot timer.
resolve|resolve <host|ip>|public|Resolve a hostname or IP address.
rnick|rnick #channel|public|Pick a random nick from a channel.
say|say #channel <text>|admin|Send a channel message through the bot.
searchcmd|searchcmd <keyword> [limit]|public|Search dynamic PUBLIC_COMMANDS entries.
seen|seen <nick>|public|Show when a nick was last seen.
showcmd|showcmd <command>|public|Display a dynamic PUBLIC_COMMANDS command.
showcommands|showcommands [#channel]|public|List commands available for your level on a channel.
song|song|public|Show the current Icecast song or stream title.
status|status|admin|Show bot runtime status.
tellme|tellme <prompt>|public|Ask the configured ChatGPT/OpenAI integration; output is rendered for IRC in at most two lines.
chatgpt|chatgpt <prompt>|public|Alias for tellme.
openai|openai help|owner|Show and change safe OpenAI/tellme runtime settings.
gemini|gemini <prompt>|public|Ask Google Gemini in at most two IRC-rendered lines. Requires the per-channel +Gemini chanset.
timers|timers|admin|List bot timers.
tmdb|tmdb <movie or show>|public|Search TMDB when configured.
tmdblangset|tmdblangset #channel <lang>|channel admin|Set TMDB language for a channel.
topic|topic #channel <topic>|private/admin|Change the topic of a channel.
topcmd|topcmd|authorized|Show most used dynamic commands.
topsay|topsay [#channel]|public|Show top talkers.
unban|unban #channel <mask|id>|operator+|Remove a ban from a channel.
unignore|unignore <nick|mask>|admin|Remove an ignore entry.
uptime|uptime|public|Show bot uptime.
userinfo|userinfo <nick>|admin|Show information about a user.
users|users|admin|List or count known users.
verify|verify|public|Verify your authentication or account state.
version|version|public|Show bot version.
update|update [check\|status\|now [X.Y SHA]]|public|Check development updates, show local updater status, or install an approved stable tag with its full commit SHA. Master+.
voice|voice #channel [nick]|operator+|Give voice on a channel.
previsions|previsions <city[,CC]> [| <city[,CC]>]|public|Two-day forecasts in French on +Weather channels.
weather|weather <city> / weather forecast <city[,CC]> [| <city[,CC]>]|public|Current conditions or two-day forecasts on +Weather channels. Compare cached conditions with weather compare.
whereis|whereis <nick>|public|Locate a nick or channel when known.
whoami|whoami|public|Show who the bot thinks you are.
whotalk|whotalk #channel|public|Show channel talk statistics.
whotalks|whotalks #channel|public|Alias for whotalk.
xlogin|xlogin [status]|master|Check the configured X account and recover authentication; alias for xauth.
xauth|xauth [status]|master|Verify or show Undernet X authentication and configured +x. Uses private configuration only.
yomomma|yomomma|public|Return a yomomma joke.
yt|yt <query>|public|Search YouTube when configured.

# --- Wave IV-V commands added 2025-2026 ---
# Fun / random
8ball|8ball <question>|public|Ask the Magic 8-ball a yes/no question.
choose|choose <a> | <b>|public|Random pick. Weight opt:N. Deduplicates (empty result → error).
flip|flip|public|Flip a coin (heads or tails).
morse|morse <text> or morse -d <code>|public|Encode text or decode Morse. Separate letters with spaces and words with /.
roll|roll [NdN]|public|Roll dice. Defaults to 1d6. Supports NdN format (e.g. 2d6, 1d20).
slap|slap [nick]|public|Slap a nick with a random object via CTCP ACTION.

# Analytics / stats
abbrev|abbrev <text>|public|Generate an acronym from the initials of each word.
active|active [period]|public|List nicks active in the last N hours or days (e.g. 24h, 7d).
calclast|calclast [1-3 or clear]|public|Show your most recent !calc results or clear your own session history.
calc|calc <expression>|public|Evaluate a safe calculator expression. Use calc functions for runnable examples.
convert|convert <value> <from> [to/in/en/vers] <to>|public|!convert 255 dec to hex · !convert 48 69 hex to string · !convert 12,5 EUR en CAD · !convert 3 pieds en cm · !convert bases [fr/en] · !convert help / aide · !convert units / unités · !convert currencies / devises
stats|stats [nick]|public|Show channel/user statistics.
top|top [limit]|public|Show top channel activity statistics.
compare|compare <nick1> <nick2>|public|Compare message counts between two nicks on the channel.
heatmap|heatmap [nick]|public|Show hourly activity chart as ASCII bars.
monthstats|monthstats [nick]|public|Show activity count per month for the last 12 months.
streak|streak [nick]|public|Show consecutive days of activity on the channel.
when|when <nick>|public|Show when a nick first appeared on the channel.
wordcount|wordcount [nick]|public|Count distinct words spoken by a nick on the channel.

# Karma
karma|karma [+/-/++/--] [nick]|public|Show karma or vote: !karma + <nick>, !karma - <nick>, nick++ or nick--. Votes require the nick on the channel.
karmawatch|karmawatch [nick]|public|Watch a nick's karma. Get notified on any vote (max 5 watches). Toggle on/off.
karmainfo|karmainfo <nick>|public|Detailed karma stats: received, given, top voter.
karmgraph|karmgraph [nick]|public|ASCII sparkline of karma changes over the last 7 days.
karmadiff|karmadiff [nick]|public|Show karma delta for nick in the last 24h.
karmareset|karmareset <nick>|master|Reset a nick's karma to 0 on this channel.
karmatop|karmatop [n]|public|Show the top N karma scores (default 5). Use 'karmatop bottom [n]' for lowest scores.
karmahist|karmahist [nick]|public|Show the last 5 karma changes on the channel (optionally filtered by nick).

# Reminders
remind|remind [!] <nick> <msg>|public|Set a reminder (rappel). Example: remind Alice dans 10m café. Once due, it is posted when the recipient joins or speaks in this channel. Check sent reminders with remindlist. Subcommands: list, cancel <id>/all, show.
tell|tell <nick> <msg>|public|Leave a message for a nick, delivered when they next join or speak here.
remindsnooze|remindsnooze <id> <delay>|public|Snooze a reminder by 30m, 2h, 1d etc.
remindlist|public|List your pending reminders with remaining time and urgent flag.

# Quotes
quotecount|quotecount [nick]|public|Count quotes by author on the channel.
topquote|topquote [n]|public|Channel hall of fame: the most-recalled quotes (default 5, max 10). Alias: halloffame
halloffame|halloffame [n]|public|Alias for topquote.
quote|quote [nick] | quote add <text> | quote count [nick]|public|Quote alias: fetch by nick, add a quote, or count quotes.

# Notes (in-memory, reset on restart)
note|note <msg>|public|Save a note (max 200 chars, max 10). !notes to list/del/search/export.
notes|notes [del <n>]|public|List or delete personal notes.

# Polls
poll|poll [secs] [weighted] <q> | opt1[:N] | opt2|public|Start a poll. 'weighted' enables weighted options (opt:N).
pollextend|pollextend <secs>|public|Extend the current poll timer by N seconds (10-600).
pollresult|pollresult|public|Show current or last poll results.
pollvoters|pollvoters|master|Show who voted for what in the current poll.
pollstatus|public|Show the current poll status without closing it.
pollstop|pollstop|master|Close the active poll.
unvote|unvote|public|Cancel your vote in the current poll.
vote|vote <n>|public|Vote in the current poll. Shows live tally after each vote (U3).

# Social / channel memory
actualites|actualites [sujet] [en\|fr\|es]|public|Latest news on a topic (or today's headlines with no topic), searched then summarised in the channel language.
actualite|actualite [sujet] [en\|fr\|es]|public|Alias for actualites (accented forms actualités/actualité work too).
actu|actu [sujet] [en\|fr\|es]|public|Alias for actualites.
news|news [sujet] [en\|fr\|es]|public|Alias for actualites.
rss|rss [#channel] <list|info|add|del|set|probe|show|limit|latest|exclude> ...|public|Native per-channel RSS/Atom feeds with automatic polling; first poll is silent. Channel limits: gap=minutes, daily=rolling-24h cap. exclude manages regexp filters for automatic announcements. latest previews one recent article where requested. Changes require channel level 400+ or Administrator.
vdm|vdm [id]|public|Post one recent VDM or the exact numbered article when +VDM is enabled on the channel.
dtc|dtc [id|search text]|public|Show a random, numbered, or searched DansTonChat quote when +DansTonChat is enabled.
bashfr|bashfr [id|search text]|public|Alias for dtc.
achievements|achievements [nick|list|all|top|progress [nick]]|public|Show achievements for yourself, a nick, the catalogue, the top unlocks, or how close you are to the next ones.
achievs|achievs [nick|list|all|top|progress [nick]]|public|Alias for achievements.
profil|profil [nick]|public|Show a compact channel profile for a nick.
profile|profile [nick]|public|Alias for profil.
radar|radar [Nd]|public|Show current or historical channel activity radar.
dashboard|dashboard|public|Show a compact dashboard for the current channel.
chanstats|chanstats|public|Alias for dashboard.
leaderboard|leaderboard [msgs|karma|trivia|duels|achievs] [24h|7d|30d] [full]|public|Show channel rankings, optionally limited to recent msgs/karma. Administrator+.
lb|lb [msgs|karma|trivia|duels|achievs] [24h|7d|30d] [full]|public|Alias for leaderboard. Administrator+.
awards|awards [7d|30d]|public|Celebrate recent channel roles across activity, karma, quotes and factoids.
yearbook|yearbook [YYYY]|public|Revisit a channel year: activity, peaks, top voices, quotes and factoids. Defaults to the last completed year.
chronos|chronos [short|full]|public|Show a compact or full narrative timeline of the current channel.
chrono|chrono [short|full]|public|Alias for chronos.
timeline|timeline [short|full]|public|Alias for chronos.
features|features|public|Show active channel capabilities and important chansets.
capabilities|capabilities|public|Alias for features.
caps|caps|public|Alias for features.
observatory|observatory|public|Show a compact live channel and bot status view.
obs|obs|public|Alias for observatory.
recap|recap [30m\|2h] [ai] [en\|fr\|es]|public|Summarize what you missed on this channel (stats, or AI summary with 'ai'; the AI summary follows the channel language unless forced).
onthisday|onthisday [MM-DD]|public|Resurface what happened on this channel on a calendar day (today, or a given MM-DD) in past years. Alias: otd
otd|otd|public|Alias for onthisday.
memory|memory [YYYY-MM-DD] / memory find <text>|public|Privately revisit an old channel day, or find saved quotes and factoids. No argument: random day older than 30 days. Souvenirs du salon: memory find café (requires +OnThisDay).
learn|learn <keyword> = <value>|public|Store a shared channel fact. Recall with whatis.
whatis|whatis <keyword>|public|Recall a shared channel fact stored with learn. Shortcut: ?keyword
forget|forget <keyword>|public|Delete a channel fact (author or channel op only).
factoids|factoids [pattern\|top]|public|List channel facts (glob pattern), or 'top' for the most recalled.
factoid|factoid <keyword>|public|Show details of a fact: author, dates, recall count.
mood|mood|public|Read the channel mood: sentiment, energy, who's driving it, and today's peak hour.
milestone|milestone|public|Show channel milestones: total messages, next round milestone, progress and ETA. Alias: milestones
milestones|milestones|public|Alias for milestone.
ambiance|ambiance|public|Alias for mood.

# Games / playful commands
duel|duel <nick>|public|Challenge a present nick to a d20 duel. Gated by chanset +Games.
horoscope|horoscope [nick\|signe]|public|Show a deterministic daily IRC horoscope. Public use is gated by +Games.
horo|horo [nick\|signe]|public|Alias for horoscope.
compat|compat <nick1> [nick2]|public|Compare IRC affinity between two nicks. Gated by +Games.
affinity|affinity <nick1> [nick2]|public|Alias for compat.
quotegame|quotegame [stop|top]|public|Guess who said a stored quote. Uses a proactive 60s timer. Gated by +Games.
qg|qg [stop|top]|public|Alias for quotegame.

# Trivia
triviareset|triviareset <nick>|master|Reset a nick's trivia score in DB.
triviatop|triviatop [n]|public|Show top trivia scores from DB (hall of fame, max 15).
triviastop|triviastop|master|Stop the active trivia game on this channel.
trivia|trivia [fr/en] [category] [difficulty] or trivia [fr/en] start N|public|Trivia in French (OpenQuizzDB) or English (Open Trivia DB). 'categories' to list; 'help' for usage.
triviascore|triviascore|public|Show trivia scores for the current channel session.

# Dictionary / external
define|define <word>|public|Look up a word definition from Wiktionary.
wikipedia|wikipedia <keyword>|public|Search Wikipedia in the channel language; requires +Wikipedia.
ddg|ddg <keywords>|public|Search DuckDuckGo in the channel language with short result links; requires +ddg.
iss|iss|public|Show the latest ISS position, country or sea, altitude and speed with a map link.
livre|livre [détails] <titre>|public|Find a book on Open Library. Use détails for a summary excerpt and subjects.
book|book [details] <title>|public|Find a book on Open Library. Use details for a summary excerpt and subjects.

# AI
ai|ai <prompt>|public|Ask Claude in at most two IRC-rendered lines. Subcommands: [#channel] summary (Administrator+; Master+ to publish another channel here) [periode] [N] [Nl] [public] [en/fr/es] [nick] (details: ai summary help), pin, relay, forget, models, stats, reset, history, ai persona.
claude|claude <prompt>|public|Alias for ai.

# Misc
spike|spike|public|Show Spike memorial image.
last|last <nick>|public|Show the last message posted by a nick on this channel.
alias|alias <alias> <command>|owner|Create or manage IRC command aliases (alias list, alias del <alias>).
testcmd|testcmd <command> [arguments]|admin|Preview a dynamic command privately, including held commands; does not change hits.
cmdvars|cmdvars|public|List dynamic template variables, random choices and Unicode naming rules.
MEDIABOT_INTERNAL_HELP
}

sub internal_commands {
    my ($duplicates) = @_;
    return _parse_catalogue(catalogue_text(), $duplicates);
}

# Resolve against the live channel policy on each help request.
sub command_entry {
    my ($manager, $ctx, $name, $native) = @_;
    return $native unless $manager;
    my $mount = $manager->migrated_command_help($ctx, $name) or return $native;
    return {
        plugin => $mount->{plugin},
        desc   => $mount->{description},
        level  => $native->{level},
    };
}

sub search_commands {
    my ($manager, $ctx, $catalogue, $term) = @_;
    my $needle = lc $term;
    my @matches;
    for my $name (sort keys %$catalogue) {
        my $entry = command_entry($manager, $ctx, $name, $catalogue->{$name});
        my $text = join ' ', $name, map { $entry->{$_} // '' } qw(syntax level desc);
        push @matches, $name if index(lc($text), $needle) >= 0;
    }
    return @matches;
}

sub _parse_catalogue {
    my ($raw, $duplicates) = @_;
    my %help;
    for my $line (split /\n/, $raw) {
        next if $line =~ /^\s*$/;
        next if $line =~ /^\s*#/;   # mb485: skip heredoc comments (were parsed as ghost commands)

        # Format is:
        #   command|syntax|level|description
        #
        # The syntax itself may contain pipes, for example:
        #   ban #channel <mask|nick> [duration]
        #   date [timezone|user]
        #
        # So we parse from both ends instead of blindly using split(..., 4).
        my @fields = split /\|/, $line;
        my $cmd    = shift @fields;
        my $desc   = pop @fields;
        my $level  = pop @fields;
        my $syntax = join('|', @fields);

        next unless defined $cmd && length $cmd;

        my $key = lc $cmd;
        if (exists $help{$key}) {
            push @$duplicates, $key if $duplicates;
            next;
        }

        $help{$key} = {
            syntax => defined($syntax) && length($syntax) ? $syntax : $cmd,
            level  => defined($level)  && length($level)  ? $level  : 'unknown',
            desc   => defined($desc)   && length($desc)   ? $desc   : 'No description available yet.',
        };
    }

    return %help;
}

1;
