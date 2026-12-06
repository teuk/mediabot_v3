package require json
package require json::write

proc sample_text {http} {
    if {![dict get $http ok]} {
        return "USNO is unavailable for this sample."
    }
    if {[catch {
        set calendar [json::json2dict [dict get $http body]]
        set phase [dict get [lindex [dict get $calendar phasedata] 0] phase]
    }]} {
        return "USNO returned an invalid lunar sample."
    }
    if {$phase ni {{New Moon} {First Quarter} {Full Moon} {Last Quarter}}} {
        return "USNO returned an invalid lunar sample."
    }
    return "USNO sample from 2026-12-06: $phase."
}

fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8
set request [json::json2dict [read stdin]]
set text [sample_text [dict get $request data http]]
set action [json::write object type [json::write string reply] text [json::write string $text]]
puts [json::write object protocol [json::write string mediabot-script-v1] \
    ok true actions [json::write array $action]]
