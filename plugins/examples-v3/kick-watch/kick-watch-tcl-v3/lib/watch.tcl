package require json
package require json::write

fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8

set request [json::json2dict [read stdin]]
set data [dict get $request data]
if {[dict get $request event] ne "irc.channel.kick"
    || [dict get $data version] != 1 || [dict get $data handler] ne "report_kick"} {
    error "Unsupported workshop event"
}

set actions [json::write array]
if {[dict get $data kicked] eq [dict get $data config watch_nick]} {
    set actor [dict get $data nick]
    set reply [json::write object type [json::write string reply] \
        text [json::write string "Le pseudo surveillé a été exclu par $actor."]]
    set actions [json::write array $reply]
}
puts [json::write object protocol [json::write string mediabot-script-v1] \
    ok true actions $actions]
