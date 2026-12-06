package require json
package require json::write

proc probe_text {response} {
    set status [dict get $response status]
    if {![dict get $response ok] || $status != 200} {
        set reason "http_$status"
        if {[dict exists $response error] && [dict get $response error] ne ""} {
            set reason [dict get $response error]
        }
        return "Tcl HTTPS $status | ECHEC ($reason)"
    }

    set body [dict get $response body]
    if {![regexp -line {^Contact:[ \t]+[^ \t\r\n]} $body]} {
        return "Tcl HTTPS 200 | ECHEC (Contact absent)"
    }

    set bytes [string length [encoding convertto utf-8 $body]]
    return "Tcl HTTPS 200 | $bytes octets | Contact OK"
}

fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8
set request [json::json2dict [read stdin]]
set text [probe_text [dict get $request data http]]
set action [json::write object type [json::write string reply] text [json::write string $text]]
puts [json::write object protocol [json::write string mediabot-script-v1] \
    ok true actions [json::write array $action]]
