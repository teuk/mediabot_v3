package require json
package require json::write

fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8

proc icebreaker {data} {
    set questions [dict create \
        music [list \
            {If your week had a soundtrack, which song would open it?} \
            {Which album would you like to hear again for the first time?}] \
        games [list \
            {Which game would you teach a friend in five minutes?} \
            {Which game world would you spend a weekend in?}]]

    set args [dict get $data args]
    set topic [dict get $data config default_topic]
    set number 1
    if {[llength $args] > 0} {
        set topic [string tolower [lindex $args 0]]
    }
    if {[llength $args] > 1} {
        set number [lindex $args 1]
    }

    if {[llength $args] > 2 || ![dict exists $questions $topic] || $number ni {1 2}} {
        set topics [join [lsort [dict keys $questions]] {, }]
        return [list notice "Topics: $topics. Pick question 1 or 2."]
    }

    set text [lindex [dict get $questions $topic] [expr {$number - 1}]]
    return [list reply $text]
}

set request [json::json2dict [read stdin]]
lassign [icebreaker [dict get $request data]] type text
set action [json::write object type [json::write string $type] text [json::write string $text]]
puts [json::write object protocol [json::write string mediabot-script-v1] \
    ok true actions [json::write array $action]]
