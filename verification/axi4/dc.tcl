if {[catch {
    set root $::env(RING_BUS_ROOT)
    set_app_var target_library {}
    set_app_var link_library "*"
    file mkdir work
    define_design_lib WORK -path ./work
    set f [open $root/rtl/axi4/axi4_ring_dma.f]
    set sources {}
    while {[gets $f line] >= 0} {
        lappend sources $root/$line
    }
    close $f
    lappend sources $root/integration/capacity/board.sv
    if {![analyze -format sverilog $sources]} {error "analyze failed"}
    foreach {top bits} {axi4_ring_dma 33 board 23} {
        elaborate $top
        if {![link]} {error "link failed for $top"}
        if {$top eq "board"} {
            current_design [get_attribute [get_cells u_ring] ref_name]
        }
        foreach port {s_axi_awaddr s_axi_araddr} {
            if {[sizeof_collection [get_ports ${port}*]] != $bits} {
                error "$top: expected $bits bits on $port"
            }
        }
        if {![check_design]} {error "check_design failed for $top"}
        puts "PASS $top address bits=$bits"
        remove_design -all
    }
} reason]} {
    puts stderr "FAIL DC compatibility: $reason"
    exit 1
}
puts "PASS DC compatibility"
exit
