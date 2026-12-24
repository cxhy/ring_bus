`timescale 1ns/1ps
package ring_dv_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    `include "ring_types.svh"

    class ring_access_seq extends uvm_sequence #(ring_bus_item);
        ring_bus_item item;
        function new(string name = "ring_access_seq");
            super.new(name);
        endfunction
        virtual task body();
            start_item(item);
            finish_item(item);
        endtask
    endclass

    class ring_seq_cpu extends ring_cpu;
        local uvm_sequencer #(ring_bus_item) sequencer;

        local ring_state signals;
        function new(uvm_sequencer #(ring_bus_item) sequencer, ring_state signals);
            if (sequencer == null) `uvm_fatal("RB_SEQ", "Missing CPU sequencer")
            this.sequencer = sequencer;
            this.signals = signals;
        endfunction

        virtual task access(input bit wr, input ring_addr addr,
                            inout ring_word data, output ring_status status);
            ring_access_seq seq = new();
            seq.item = new();
            seq.item.stamp(signals);
            seq.item.wr = wr;
            seq.item.addr = addr;
            seq.item.data = data;
            seq.start(sequencer);
            data = seq.item.data;
            status = seq.item.status;
        endtask
    endclass

    `include "ring_api.svh"
endpackage
