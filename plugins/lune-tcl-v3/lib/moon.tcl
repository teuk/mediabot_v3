package require json
package require json::write

namespace eval ::moon {
    variable names {
        {New Moon} {Nouvelle lune}
        {First Quarter} {Premier quartier}
        {Full Moon} {Pleine lune}
        {Last Quarter} {Dernier quartier}
    }
    variable max_bytes 16384
    variable fresh_seconds 86400
}

# Work in UTC from the USNO calendar through to the IRC reply.
proc ::moon::parse {body} {
    variable names
    variable max_bytes
    if {[string bytelength $body] > $max_bytes} {
        error "Moon data exceeds the response limit"
    }
    set data [json::json2dict $body]
    if {[dict exists $data error]} {
        error "Moon data request failed"
    }
    set phases [dict get $data phasedata]
    if {[llength $phases] != 8} {
        error "Incomplete moon data"
    }
    set events {}
    foreach row $phases {
        set phase [dict get $row phase]
        set year [dict get $row year]
        set month [dict get $row month]
        set day [dict get $row day]
        set time [dict get $row time]
        if {![dict exists $names $phase]
            || ![regexp {^[0-9]{4}$} $year]
            || ![regexp {^(1[0-2]|[1-9])$} $month]
            || ![regexp {^(3[01]|[12][0-9]|[1-9])$} $day]
            || ![regexp {^([01][0-9]|2[0-3]):[0-5][0-9]$} $time]} {
            error "Invalid lunar phase"
        }
        set stamp [format {%04d-%02d-%02d %s} $year $month $day $time]
        set epoch [clock scan $stamp -gmt 1 -format {%Y-%m-%d %H:%M}]
        if {[clock format $epoch -gmt 1 -format {%Y-%m-%d %H:%M}] ne $stamp} {
            error "Invalid lunar date"
        }
        lappend events [list $epoch $phase]
    }
    set events [lsort -integer -index 0 $events]
    set expected [dict keys $names]
    set position [lsearch -exact $expected [lindex $events 0 1]]
    set previous 0
    foreach event $events {
        lassign $event epoch phase
        if {$epoch <= $previous || $phase ne [lindex $expected $position]} {
            error "Invalid lunar phase sequence"
        }
        set previous $epoch
        set position [expr {($position + 1) % 4}]
    }
    return $events
}

proc ::moon::next_phase {events now full} {
    foreach event $events {
        lassign $event epoch phase
        if {$epoch >= $now && (!$full || $phase eq "Full Moon")} {
            return $event
        }
    }
    return {}
}

proc ::moon::fetch {now {timeout 2.2} {connect_timeout 1.4}} {
    variable max_bytes
    set date [clock format $now -format {%Y-%m-%d} -gmt 1]
    set url "https://aa.usno.navy.mil/api/moon/phases/date?date=$date&nump=8"
    # Curl's own deadline leaves time for Tcl to render before Mediabot's limit.
    set response [open [list | curl -q --silent --fail --proto =https --connect-timeout $connect_timeout \
        --max-time $timeout --max-filesize $max_bytes -- $url] r]
    try {
        fconfigure $response -encoding utf-8
        return [read $response [expr {$max_bytes + 1}]]
    } finally {
        close $response
    }
}

proc ::moon::cache_path {} {
    global env
    if {[info exists env(XDG_CACHE_HOME)] && [file pathtype $env(XDG_CACHE_HOME)] eq "absolute"} {
        set root $env(XDG_CACHE_HOME)
    } elseif {[info exists env(HOME)] && [file pathtype $env(HOME)] eq "absolute"} {
        set root [file join $env(HOME) .cache]
    } else {
        return ""
    }
    return [file join $root mediabot lune-tcl-v3 phases.json]
}

proc ::moon::read_cache {path} {
    variable max_bytes
    if {$path eq "" || ![file isfile $path]} {
        error "Cache unavailable"
    }
    set cache [open $path r]
    try {
        fconfigure $cache -encoding utf-8
        return [read $cache [expr {$max_bytes + 1}]]
    } finally {
        close $cache
    }
}

# Replace the cache only after a complete response has passed validation.
proc ::moon::write_cache {path body} {
    set directory [file dirname $path]
    file mkdir $directory
    set cache [file tempfile temporary [file join $directory .phases]]
    try {
        try {
            fconfigure $cache -encoding utf-8
            puts -nonewline $cache $body
        } finally {
            close $cache
        }
        file rename -force -- $temporary $path
    } finally {
        file delete -- $temporary
    }
}

proc ::moon::lookup {now full path {fetch_command ::moon::fetch}} {
    variable fresh_seconds
    set cached {}
    if {![catch {
        set age [expr {$now - [file mtime $path]}]
        if {$age >= 0} {
            set cached [next_phase [parse [read_cache $path]] $now $full]
        }
    }] && $cached ne {} && $age >= 0 && $age < $fresh_seconds} {
        return $cached
    }

    if {[catch {
        set body [{*}$fetch_command $now]
        set event [next_phase [parse $body] $now $full]
        if {$event eq {}} {
            error "No upcoming lunar phase"
        }
    }]} {
        # The catalog describes predicted phases. A cached event can still be
        # used during an outage as long as it is still ahead of the query time.
        return $cached
    }
    if {$path ne ""} {
        catch {write_cache $path $body}
    }
    return $event
}

proc ::moon::command {data now path {fetch_command ::moon::fetch}} {
    variable names
    set french [expr {[dict get $data handler] eq "moon_fr"}]
    set selector [expr {$french ? "pleine" : "full"}]
    set arguments [dict get $data args]
    set full [expr {[llength $arguments] == 1 && [string equal -nocase [lindex $arguments 0] $selector]}]
    if {[llength $arguments] && !$full} {
        return [list notice [expr {$french ? {Syntaxe : !lune [pleine]} : {Usage: !moon [full]}}]]
    }

    set event [lookup $now $full $path $fetch_command]
    if {$event eq {}} {
        return [list notice [expr {$french
            ? "Phases lunaires temporairement indisponibles."
            : "Lunar phases are temporarily unavailable."}]]
    }

    lassign $event epoch phase
    set date [clock format $epoch -gmt 1 -format {%Y-%m-%d}]
    set time [clock format $epoch -gmt 1 -format {%H:%M}]
    set symbol [dict get {{New Moon} 🌑 {First Quarter} 🌓 {Full Moon} 🌕 {Last Quarter} 🌗} $phase]
    if {$french} {
        set phase [dict get $names $phase]
        return [list reply "$symbol $phase · $date à $time UTC · USNO"]
    }
    return [list reply "$symbol $phase · $date at $time UTC · USNO"]
}

proc ::moon::main {} {
    fconfigure stdin -encoding utf-8
    fconfigure stdout -encoding utf-8
    set request [json::json2dict [read stdin]]
    lassign [command [dict get $request data] [clock seconds] [cache_path]] type text
    set action [json::write object type [json::write string $type] text [json::write string $text]]
    puts [json::write object protocol [json::write string mediabot-script-v1] \
        ok true actions [json::write array $action]]
}

if {[file normalize [info script]] eq [file normalize $::argv0]} {
    if {$::argv eq {--refresh}} {
        if {[catch {
            set now [clock seconds]
            set path [::moon::cache_path]
            if {$path eq ""} {
                error "A cache directory is required"
            }
            set body [::moon::fetch $now 10 4]
            if {[::moon::next_phase [::moon::parse $body] $now 0] eq {}} {
                error "No upcoming lunar phase"
            }
            ::moon::write_cache $path $body
        }]} {
            puts stderr "Unable to refresh the USNO lunar phase cache."
            exit 1
        }
        puts "USNO lunar phase cache refreshed."
    } else {
        ::moon::main
    }
}
