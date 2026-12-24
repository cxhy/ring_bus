`timescale 1ns/1ps
package soc_pkg;
    import uvm_pkg::*;
    import ring_dv_pkg::*;
    import ring_env_pkg::*;
    import ring_observer_pkg::*;
`ifdef DV_RAL
    import ring_ral_pkg::*;
`endif
`ifdef DV_UVMF
    import uvmf_base_pkg::*;
    typedef uvmf_environment_base soc_base;
`else
    typedef uvm_env soc_base;
`endif
    `include "uvm_macros.svh"
    `include "host_ports.svh"

    class soc_vseqr extends uvm_sequencer #(uvm_sequence_item);
        `uvm_component_utils(soc_vseqr)
        ring_api api;
        ring_reference model;
`ifdef DV_RAL
        ring_ral ral;
`endif
        function void reset_mirror();
`ifdef DV_RAL
            ral.root.reset();
`endif
        endfunction
        ring_scoreboard sb;
        virtual rb_io io;
        function new(string name, uvm_component parent);
            super.new(name,parent);
        endfunction
    endclass

    class soc_env extends soc_base;
        `uvm_component_utils(soc_env)
        virtual rb_io io;
        virtual ring_tap tap;
        ring_addr base;
        soc_state signals;
        soc_cpu cpu;
        soc_memory mem;
        soc_driver driver;
        uvm_sequencer #(ring_bus_item) seqr;
        soc_vseqr vsqr;
        ring_subenv sub;
        ring_monitor mon;
        ring_scoreboard sb;
        bit bare, passive, external_tap, host_check, callback;
`ifdef DV_RAL
        ring_ral ral;
        uvm_reg_predictor #(ring_bus_item) predictor;
`endif

        function new(string name, uvm_component parent);
            super.new(name,parent);
        endfunction

        function void build_phase(uvm_phase phase);
            ring_env_config active = new("initiator");
            ring_env_config cfg = new("observer");
            ring_seq_cpu adapter;
            super.build_phase(phase);
            if (!uvm_config_db#(virtual rb_io)::get(this,"","io",io) ||
                !uvm_config_db#(virtual ring_tap)::get(this,"","tap",tap) ||
                !uvm_config_db#(ring_addr)::get(this,"","base",base))
                `uvm_fatal("HOST_CONFIG","Missing host pins or base")
            bare = $test$plusargs("BARE");
            passive = $test$plusargs("PASSIVE");
            external_tap = bare || $test$plusargs("TLM");
            host_check = bare || $test$plusargs("HOST_CHECK");
            callback = $test$plusargs("CALLBACK");
            if (bare && passive) `uvm_fatal("HOST_CONFIG","PASSIVE needs a subenv")
            signals = new(io);
            cpu = new(io,base,signals);
            mem = new(io);
            vsqr = soc_vseqr::type_id::create("vsqr",this);
`ifdef RB_SVT
            cpu.vip = ring_vip_pkg::ring_env::type_id::create("vip",this);
            cpu.vip.io = io;
`endif
`ifdef DV_RAL
            if ($test$plusargs("PREDICTOR")) predictor = new("predictor",this);
            if (!uvm_config_db#(ring_ral)::get(this,"","ral",ral) || callback)
                `uvm_fatal("HOST_CONFIG","RAL example requires host CPU sequencer")
`endif
            if (callback) active.cpu = cpu;
            else begin
                seqr = new("cpu_seqr",this);
                driver = soc_driver::type_id::create("driver",this);
                driver.port = cpu;
                adapter = new(seqr,signals);
                active.cpu = adapter;
            end
            active.mode = UVM_ACTIVE;
            active.mem = mem;
            active.signals = signals;
            active.base = base;
            active.m0_first = 64'h10_0000_0000;
            active.m0_last  = 64'h10_ffff_ffff;
            active.m1_first = active.m0_first;
            active.m1_last = active.m0_last;
            if (!active.valid()) `uvm_fatal("HOST_CONFIG","Invalid map")
            if (bare || passive) vsqr.api = new(active);
            else cfg = active;
            if (external_tap) begin
                uvm_config_db#(virtual ring_tap)::set(this,"monitor","tap",tap);
                mon = ring_monitor::type_id::create("monitor",this);
            end else cfg.tap = tap;
            if (host_check) sb = ring_scoreboard::type_id::create("checker",this);
            else cfg.streams = '1;
            if (!bare) begin
                if ($test$plusargs("BAD_OWNER")) cfg.mode = UVM_PASSIVE;
                uvm_config_db#(ring_env_config)::set(this,"ring","cfg",cfg);
                sub = ring_subenv::type_id::create("ring",this);
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            if (!callback) driver.seq_item_port.connect(seqr.seq_item_export);
`ifdef DV_RAL
            vsqr.ral = ral;
            ral.connect(seqr,signals,predictor == null);
            if (predictor != null) begin
                ring_reg_adapter convert = new(signals);
                predictor.map = ral.root.default_map;
                predictor.adapter = convert;
                driver.completed.connect(predictor.bus_in);
            end
`endif
            if (!external_tap) mon = sub.mon;
            if (!host_check) sb = sub.sb;
            if (external_tap || host_check) mon.ap.connect(sb.actual);
            if (!bare && !passive) vsqr.api = sub.api;
            vsqr.sb = sb;
            vsqr.model = new(sb,3);
            vsqr.io = io;
        endfunction

        task run_phase(uvm_phase phase);
            signals.track();
        endtask
    endclass

    `include "scenarios.svh"

    class soc_test extends uvm_test;
        `uvm_component_utils(soc_test)
        soc_env host;

        function new(string name, uvm_component parent);
            super.new(name,parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            host = soc_env::type_id::create("host",this);
        endfunction

`ifdef DV_RAL
        task reset_frontdoor();
            uvm_reg reg_lo = host.ral.model.DMA_IN.DDR_LO;
            uvm_status_e status;
            uvm_reg_data_t value;
            fork
                reg_lo.write(status,32'hcafe_0020,UVM_FRONTDOOR);
                begin
                    do @(posedge host.io.clk); while (!host.io.s_axi_awvalid);
                    host.io.reset();
                end
            join
            if (status != UVM_NOT_OK) `uvm_fatal("RING_RAL","Canceled write was accepted")
            host.vsqr.reset_mirror();
            if (reg_lo.get_mirrored_value() !== 0) `uvm_fatal("RING_RAL","Stale mirror")
            reg_lo.peek(status,value);
            if (status != UVM_IS_OK || value !== 0) `uvm_fatal("RING_RAL","Stale hardware")
            `uvm_info("RING_RESET","In-flight write canceled, mirror and DUT reset",UVM_LOW)
        endtask
`endif
        task queued_reset();
            ring_access_seq holder = new("holder");
            ring_status status;
            int unsigned start_count = host.cpu.transfers;
            host.seqr.grab(holder);
            fork
                host.vsqr.api.reg_write(3,7,'hbad0_1234,status);
                begin
                    repeat (3) @(negedge host.io.clk);
                    host.io.reset();
                    host.seqr.ungrab(holder);
                end
            join
            host.vsqr.reset_mirror();
            if (status != RB_RESET || host.cpu.transfers != start_count ||
                host.driver.discarded != 1)
                `uvm_fatal("QUEUE","Old write escaped reset isolation")
            `uvm_info("QUEUE","Queued CPU write canceled before transport",UVM_LOW)
        endtask

        task run_phase(uvm_phase phase);
            soc_smoke seq = new();
            ring_status rc;
            int total;
            phase.raise_objection(this);
            host.io.reset();
            if (host.passive) begin
                host.sub.api.reg_write(3,42,1,rc);
                if (rc != RB_PASSIVE || host.cpu.transfers)
                    `uvm_fatal("OWNERSHIP","Passive agent initiated CPU traffic")
                host.sub.api.ddr_write(64'h10_0000_0000,1,rc);
                if (rc != RB_PASSIVE || host.mem.writes)
                    `uvm_fatal("OWNERSHIP","Passive agent changed DDR")
            end
`ifdef DV_RAL
            host.ral.smoke(host.predictor);
            if (host.cpu.transfers != 6) `uvm_fatal("RING_RAL","Expected six frontdoor transfers")
            reset_frontdoor();
`endif
            if ($test$plusargs("QUEUED_RESET")) queued_reset();
            host.vsqr.api.reg_write(4,0,1,rc);
            if (rc != RB_INVALID) `uvm_fatal("MAP","Accepted unpopulated node")
            if ($test$plusargs("TASK")) run_scenarios(host.vsqr);
            else seq.start(host.vsqr);
            repeat (8) @(negedge host.io.clk);
            host.sb.check_empty();
`ifdef DV_RAL
            if (host.predictor != null) begin
                if (host.ral.model.DMA_IN.DDR_LO.get_mirrored_value() !== 'h2000 ||
                    host.ral.model.DMA_OUT.DDR_LO.get_mirrored_value() !== 0)
                    `uvm_fatal("RING_RAL","Explicit prediction after reset or API writes failed")
                `uvm_info("PREDICTOR","API write and reset visible in mirror",UVM_LOW)
            end
`endif
            foreach (host.sb.matched[i]) begin
                if (!host.sb.matched[i] || host.sb.matched[i] != host.mon.observed[i] ||
                    host.sb.ignored[i]) `uvm_fatal("ACCOUNTING",$sformatf("stream %0d",i))
                total += host.sb.matched[i];
            end
            if (!host.callback && host.driver.requests != host.cpu.transfers + host.driver.discarded)
                `uvm_fatal("ACCOUNTING","CPU item count differs from host accesses")
            `uvm_info("DV_PASS",$sformatf("base=%h cpu=%0d DDR=%0dw/%0dr observed=%0d reset=%0d",
                host.base,host.cpu.transfers,host.mem.writes,host.mem.reads,total,
                host.mon.observed[RESET]),UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass
endpackage
