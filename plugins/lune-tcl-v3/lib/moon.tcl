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
    variable retry_seconds 300
    variable calendar [file join [file dirname [file normalize [info script]]] .. data usno-phases-2026-2027.json]
}

# Work in UTC from the USNO calendar through to the IRC reply.
proc ::moon::parse {body {max_phases 8}} {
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
    if {[llength $phases] < 8 || [llength $phases] > $max_phases} {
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

proc ::moon::fetch {now {timeout 2.2} {connect_timeout 1.4} {verbose 0}} {
    variable max_bytes
    set date [clock format $now -format {%Y-%m-%d} -gmt 1]
    set url "https://aa.usno.navy.mil/api/moon/phases/date?date=$date&nump=8"
    # Curl's own deadline leaves time for Tcl to render before Mediabot's limit.
    set command [list | curl -q --silent --fail --proto =https --connect-timeout $connect_timeout \
        --max-time $timeout --max-filesize $max_bytes]
    if {$verbose} {
        lappend command --show-error
    }
    set response [open [list {*}$command -- $url] r]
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
        # Tcl rename treats an existing directory as a container.
        if {[file isdirectory $path]} {
            error "Cache destination is a directory"
        }
        file rename -force -- $temporary $path
    } finally {
        file delete -- $temporary
    }
}

proc ::moon::bundled_events {} {
    variable calendar
    if {[catch {set events [parse [read_cache $calendar] 128]}]} {
        return {}
    }
    return $events
}

proc ::moon::next_bundled_phase {events now full} {
    if {$events eq {}} {
        return {}
    }
    set first_year [clock format [lindex $events 0 0] -gmt 1 -format %Y]
    if {[clock format $now -gmt 1 -format %Y] < $first_year} {
        return {}
    }
    return [next_phase $events $now $full]
}

proc ::moon::bundled_phase {now full} {
    return [next_bundled_phase [bundled_events] $now $full]
}

proc ::moon::cached_phase {now full path} {
    if {[catch {set age [expr {$now - [file mtime $path]}]}] || $age < 0
        || [catch {set events [parse [read_cache $path]]}]} {
        return [list {} 0]
    }
    return [list [next_phase $events $now $full] $age]
}

proc ::moon::clear_retry_marker {path} {
    catch {
        if {[file isfile $path]} {
            file delete -- $path
        }
    }
}

proc ::moon::retry_remaining {now path} {
    variable retry_seconds
    if {$path eq "" || ![file isfile "$path.retry"]
        || [catch {file mtime "$path.retry"} timestamp] || $timestamp > $now} {
        return 0
    }
    return [expr {max(0, $retry_seconds - ($now - $timestamp))}]
}

proc ::moon::lookup {now full path {fetch_command ::moon::fetch}} {
    variable fresh_seconds
    lassign [cached_phase $now $full $path] cached age
    if {$cached ne {} && $age < $fresh_seconds} {
        return $cached
    }

    set retry [expr {$path eq "" ? "" : "$path.retry"}]
    if {[retry_remaining $now $path] == 0} {
        if {![catch {
            set body [{*}$fetch_command $now]
            set events [parse $body]
            set event [next_phase $events $now $full]
        }]} {
            if {$event ne {}} {
                if {$path ne ""} {
                    catch {write_cache $path $body}
                    clear_retry_marker $retry
                }
                return $event
            }
            # A full-moon miss can still supply the next quarter to !lune.
            if {$full && $path ne "" && $cached eq {}
                && [next_phase $events $now 0] ne {}} {
                catch {write_cache $path $body}
            }
        }
        if {$retry ne ""} {
            catch {write_cache $retry ""}
        }
    }
    if {$cached ne {}} {
        return $cached
    }
    return [bundled_phase $now $full]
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

proc ::moon::refresh {} {
    set now [clock seconds]
    set path [cache_path]
    if {$path eq ""} {
        error "configure XDG_CACHE_HOME or HOME to locate the cache."
    }
    if {[catch {set body [fetch $now 20 8 1]} message options]} {
        set code [dict get $options -errorcode]
        if {[lindex $code 0] eq "CHILDSTATUS"} {
            set diagnostic "HTTPS request failed (curl exit code [lindex $code 2])."
            if {[regexp -line {^curl: \([0-9]+\) [^\r\n]+} $message detail]} {
                append diagnostic "\n" [string range $detail 0 239]
            }
            error $diagnostic
        }
        error "HTTPS request could not run ($message)."
    }
    if {[catch {set next [next_phase [parse $body] $now 0]}] || $next eq {}} {
        error "USNO returned an invalid calendar or no upcoming phase."
    }
    if {[catch {write_cache $path $body} message]} {
        error "could not write the cache ($message)."
    }
    clear_retry_marker "$path.retry"
    puts "USNO lunar phase cache refreshed."
}

proc ::moon::summarize_phase {event} {
    lassign $event epoch phase
    set at [clock format $epoch -gmt 1 -format {%Y-%m-%d %H:%M UTC}]
    return "$phase on $at"
}

proc ::moon::status {now path {full 0}} {
    variable fresh_seconds
    set requested [expr {$full ? "full moon" : "phase"}]
    lassign [cached_phase $now $full $path] cached age
    set events [bundled_events]
    set bundled [next_bundled_phase $events $now $full]

    if {$cached eq {}} {
        puts "Cache: no usable upcoming $requested."
    } else {
        set state [expr {$age < $fresh_seconds ? "fresh" : "stale"}]
        puts "Cache ($state): [summarize_phase $cached]."
    }
    set remaining [retry_remaining $now $path]
    if {$remaining > 0} {
        puts "Automatic USNO requests deferred for ${remaining}s."
    }
    if {$bundled eq {}} {
        puts "Bundled USNO calendar: no upcoming $requested."
    } else {
        puts "Bundled USNO calendar: [summarize_phase $bundled]."
    }
    if {$events ne {}} {
        lassign [lindex $events end] last
        puts "Bundled coverage ends: [clock format $last -gmt 1 -format {%Y-%m-%d %H:%M UTC}]."
    }
    return [expr {$cached ne {} || $bundled ne {}}]
}

if {[file normalize [info script]] eq [file normalize $::argv0]} {
    if {$::argv eq {--refresh}} {
        if {[catch {::moon::refresh} message]} {
            puts stderr "USNO cache refresh: $message"
            if {[::moon::bundled_phase [clock seconds] 0] ne {}} {
                puts stderr "The bundled USNO calendar has upcoming phases."
            }
            exit 1
        }
    } elseif {[lindex $::argv 0] eq "--status"} {
        if {$::argv ni {{--status} {--status full}}} {
            puts stderr {Usage: --status [full]}
            exit 2
        }
        set full [expr {[llength $::argv] == 2}]
        exit [expr {![::moon::status [clock seconds] [::moon::cache_path] $full]}]
    } else {
        ::moon::main
    }
}
