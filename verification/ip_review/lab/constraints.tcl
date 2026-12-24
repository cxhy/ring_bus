# Research template only. The integrator supplies the period, uncertainty,
# IO delay budgets and groups built from the reviewed port list.
proc ring_ip_constraints {period uncertainty groups budgets} {
    if {$period <= 0 || $uncertainty < 0 || $uncertainty >= $period} {
        error "invalid clock budget"
    }
    create_clock -period $period -name ring_clock [get_ports clk]
    set_clock_uncertainty $uncertainty [get_clocks ring_clock]
    dict for {key ports} $groups {
        lassign $key direction group
        lassign [dict get $budgets $key] early late
        if {![string is double -strict $early] || ![string is double -strict $late] || $early > $late} {
            error "invalid IO budget for $key"
        }
        if {$direction eq "input"} {
            set_input_delay -clock ring_clock -min $early [get_ports $ports]
            set_input_delay -clock ring_clock -max $late [get_ports $ports]
        } elseif {$direction eq "output"} {
            set_output_delay -clock ring_clock -min $early [get_ports $ports]
            set_output_delay -clock ring_clock -max $late [get_ports $ports]
        } else {
            error "unknown direction"
        }
    }
}
