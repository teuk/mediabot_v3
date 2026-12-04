package require json
package require json::write

fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8

set request [json::json2dict [read stdin]]
set data [dict get $request data]
if {[dict get $request event] ne "irc.channel.topic"
    || [dict get $data version] != 1 || [dict get $data handler] ne "check_topic"} {
    error "Unsupported workshop event"
}

set actions [json::write array]
set required_text [dict get $data config required_text]
set topic [dict get $data topic]
if {![dict get $data is_self] && [string first $required_text $topic] < 0} {
    set text [expr {$topic eq "" ? "Sujet effacé." : "Sujet à compléter."}]
    set reply [json::write object type [json::write string reply] \
        text [json::write string "$text Texte attendu : $required_text"]]
    set actions [json::write array $reply]
}
puts [json::write object protocol [json::write string mediabot-script-v1] \
    ok true actions $actions]
