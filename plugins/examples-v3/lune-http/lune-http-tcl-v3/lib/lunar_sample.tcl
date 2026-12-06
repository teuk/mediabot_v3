package require json
package require json::write

proc sample_text {http} {
    set reference "USNO sample 2026-12-06 | New Moon 2026-12-09 00:52 UTC"
    set status [dict get $http status]
    if {![dict get $http ok] || $status != 200} {
        set reason "http_$status"
        if {[dict exists $http error] && [dict get $http error] ne ""} {
            set reason [dict get $http error]
        }
        return "$reference | local reference (HTTPS $status, $reason)"
    }

    if {[catch {
        set sample [json::json2dict [dict get $http body]]
        set phase [dict get $sample phase]
        set at [dict get $sample at_utc]
        set date [dict get $sample sample_date]
        set stamp [clock scan $at -gmt 1 -format {%Y-%m-%d %H:%M}]
        if {[dict get $sample source] ne "USNO" || $date ne "2026-12-06"
            || $phase ni {{New Moon} {First Quarter} {Full Moon} {Last Quarter}}
            || [clock format $stamp -gmt 1 -format {%Y-%m-%d %H:%M}] ne $at
            || [string compare [string range $at 0 9] $date] < 0} {
            error "invalid lunar phase"
        }
    }]} {
        return "$reference | local reference (HTTPS 200, invalid sample)"
    }

    return "USNO sample $date | $phase $at UTC | HTTPS 200"
}

fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8
set request [json::json2dict [read stdin]]
set text [sample_text [dict get $request data http]]
set action [json::write object type [json::write string reply] text [json::write string $text]]
puts [json::write object protocol [json::write string mediabot-script-v1] \
    ok true actions [json::write array $action]]
