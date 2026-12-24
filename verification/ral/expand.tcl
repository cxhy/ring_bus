proc bytes n {if {$n != 4} {error "expected 32-bit bus/register"}}
proc endian order {if {$order ne "little"} {error "unexpected byte order"}}
proc block {name at} {
    global blocks banks
    if {[string first "=" $name] < 0} {
        if {[info exists blocks($name)]} {error "duplicate block"}
        set blocks($name) $at
    } else {
        lassign [split $name =] type bank
        if {![regexp {^@(0x[[:xdigit:]]+)$} $at -> addr]} {error "invalid base"}
        if {[info exists banks($bank)]} {error "duplicate bank"}
        set banks($bank) $addr
        set base [expr {$addr + 0}]
        eval $blocks($type)
    }
}
proc system {name body} {
    if {$name ne "ring_dma"} {error "wrong system"}
    eval $body
}
proc field {name at body} {
    upvar fields fields
    if {![regexp {^@([0-9]+)$} $at -> lsb]} {error "invalid position"}
    if {[dict exists $fields $name]} {error "duplicate field"}
    set volatile 0
    eval $body
    if {$reset != 0 || $bits < 1 || $lsb+$bits > 32 || $access ni {rw wo ro w1c}} {
        error "invalid field $name"
    }
    if {($access in {ro w1c}) != $volatile} {error "volatility of $name"}
    dict set fields $name [list $access [expr {((1 << $bits)-1) << $lsb}]]
}
foreach property {bits access reset volatile} {
    proc $property value [format {upvar %s p; set p $value} $property]
}
proc register {name at body} {
    upvar base base
    global addresses
    if {![regexp {^@(0x[[:xdigit:]]+)$} $at -> offset]} {error "invalid offset"}
    set fields [dict create]
    eval $body
    set mask 0
    set addr [expr {$base + $offset}]
    if {[info exists addresses($addr)] || ($addr & 3)} {error "bad register address"}
    set addresses($addr) $name
    dict for {field spec} $fields {
        lassign $spec policy bits
        if {($mask & $bits) || ([info exists access] && $policy ne $access)} {
            error "overlap or mixed access in $name"
        }
        set mask [expr {$mask | $bits}]
        set access $policy
    }
    puts [format {check_register(33'h%09x, 32'h%08x, %s);} $addr $mask [string toupper $access]]
}
source [lindex $argv 0]
if {[array size banks] != 2 || $banks(DMA_IN) != 0x08000000 || $banks(DMA_OUT) != 0x10000000 ||
    [array size addresses] != 36} {error "bank layout"}
