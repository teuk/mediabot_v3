package require json
package require json::write

fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8

set request [json::json2dict [read stdin]]
set data [dict get $request data]
if {[dict get $request event] ne "irc.channel.join"
    || [dict get $data version] != 1 || [dict get $data handler] ne "welcome"} {
    error "Unsupported workshop event"
}

set actions [json::write array]
if {![dict get $data is_self]} {
    set greeting [dict get $data config greeting]
    set nick [dict get $data nick]
    set notice [json::write object type [json::write string notice] \
        text [json::write string "$greeting, $nick !"]]
    set actions [json::write array $notice]
}
puts [json::write object protocol [json::write string mediabot-script-v1] \
    ok true actions $actions]
