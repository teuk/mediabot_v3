package require json
package require json::write

fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8

proc channel_link {data} {
    set args [dict get $data args]
    set choice doc
    if {[llength $args] > 0} {
        set choice [string tolower [lindex $args 0]]
    }
    if {[llength $args] > 1 || $choice ni {doc support}} {
        return [list notice {Usage : lienscanal [doc|support]}]
    }

    set url [dict get $data config ${choice}_url]
    if {![regexp {^https://[A-Za-z0-9][A-Za-z0-9.-]*([/?#][!-~]*)?$} $url]} {
        return [list notice "Lien HTTPS invalide pour $choice."]
    }

    set label [expr {$choice eq "doc" ? "Documentation" : "Support"}]
    return [list reply "$label : $url"]
}

set request [json::json2dict [read stdin]]
lassign [channel_link [dict get $request data]] type text
set action [json::write object type [json::write string $type] text [json::write string $text]]
puts [json::write object protocol [json::write string mediabot-script-v1] \
    ok true actions [json::write array $action]]
