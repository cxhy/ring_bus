# Mock collections check the template's enumeration only. No timing engine runs here.
set here [file dirname [info script]]
source [file join $here constraints.tcl]
set manifest [open [file join $here ports.tsv]]
gets $manifest
set groups {}
set budgets {}
while {[gets $manifest row] >= 0} {
    lassign [split $row "\t"] name direction bits channel group
    if {$name eq "clk"} continue
    set key [list $direction $group]
    dict lappend groups $key $name
    dict set budgets $key {0.1 0.2}
}
close $manifest
proc get_ports {names} {return $names}
proc get_clocks {name} {return $name}
proc create_clock {args} {if {[lindex $args end] ne "clk"} {error "missing clock"}}
proc set_clock_uncertainty {args} {}
proc note_delay {direction args} {
    lassign $args option clock side delay names
    if {$option ne "-clock" || $clock ne "ring_clock"} {error "clock mismatch"}
    foreach name $names {dict incr ::seen [list $name $direction $side]}
}
interp alias {} set_input_delay {} note_delay input
interp alias {} set_output_delay {} note_delay output
set seen {}
ring_ip_constraints 1 0.05 $groups $budgets
dict for {key names} $groups {
    foreach name $names {
        foreach side {-min -max} {
            if {[dict get $seen [list $name [lindex $key 0] $side]] != 1} {error "duplicate $name"}
        }
    }
}
if {[dict size $seen] != 166} {error "missing IO"}
if {![catch {ring_ip_constraints 1 0.05 $groups [dict remove $budgets {input sync_reset}]} msg] ||
    ![string match {*sync_reset*} $msg]} {error "missing reset budget escaped"}
puts "PASS mocked IO grouping, 83 port names x min/max, missing synchronous reset budget detected"
