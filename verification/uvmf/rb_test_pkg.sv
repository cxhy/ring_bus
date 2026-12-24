`timescale 1ns/1ps
package rb_test_pkg;
    import uvm_pkg::*;
    import uvmf_base_pkg::*;
    import rb_check_pkg::*;
    `include "uvm_macros.svh"
`ifdef RB_SVT
    import svt_axi_uvm_pkg::*;
    import ring_vip_pkg::*;
`endif

    typedef logic [31:0] word_t;
    typedef bit [32:0] cpu_addr_t;
    typedef bit [63:0] ddr_addr_t;
    typedef bit [24:0] index_t;
    typedef enum bit {DMA_IN, DMA_OUT} direction_t;
    typedef enum bit [1:0] {FIXED, INCR, WRAP} burst_t;
    typedef struct packed {
        ddr_addr_t ddr;
        bit [5:0] node;
        index_t first;
        int unsigned count;
        word_t pattern;
    } job_t;

    class rb_env extends uvmf_environment_base;
        `uvm_component_utils(rb_env)
        virtual rb_io io;
        rb_checker mon;
`ifdef RB_SVT
        ring_env vip;
`endif
        function new(string name, uvm_component parent);
            super.new(name,parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual rb_io)::get(this,"","pins",io))
                `uvm_fatal("CONFIG","missing rb_io")
            mon = rb_checker::type_id::create("mon",this);
`ifdef RB_SVT
            vip = ring_env::type_id::create("vip",this);
            vip.io = io;
`endif
        endfunction

        task check_ddr(ddr_addr_t addr, word_t exp);
            word_t got;
            got = io.ddr.exists(addr) ? io.ddr[addr] : 'x;
            if (got !== exp) `uvm_fatal("DDR",$sformatf("%h got %h expected %h",addr,got,exp))
        endtask

        task access(input bit wr, input cpu_addr_t addr, input burst_t burst,
                    inout word_t data[], input bit [3:0] mask[], output logic [1:0] resp[]);
            bit [3:0] id = $urandom_range(15);
`ifdef RB_SVT
            cpu_burst seq = new("cpu");
            seq.address = addr;
            seq.axi_id = id;
            seq.writing = wr;
            case (burst)
                FIXED: seq.burst = svt_axi_transaction::FIXED;
                INCR: seq.burst = svt_axi_transaction::INCR;
                WRAP: seq.burst = svt_axi_transaction::WRAP;
            endcase
            seq.words = data;
            seq.strobes = mask;
            seq.start(vip.axi.master[0].sequencer);
            resp = seq.responses;
            if (!wr) data = seq.words;
`else
            resp = new[wr ? 1 : data.size()];
            if (wr) io.cpu_write(addr,burst,id,data,mask,resp[0]);
            else io.cpu_read(addr,burst,id,data,resp);
`endif
        endtask
    endclass

    class ring_test extends uvm_test;
        `uvm_component_utils(ring_test)
        rb_env env;
        rb_checker mon;
        virtual rb_io io;
        int unsigned checks, transfers;
        bit [7:0] mode_hits, split_hits;
        bit [7:0] code_hits[2];

`ifndef RB_SVT
        typedef enum {ORPHAN_RSP, ORPHAN_RETURN, WRONG_ADDRESS} link_error_t;
        covergroup fault_cg with function sample(int node, link_error_t error_kind);
            option.per_instance = 1;
            detector: coverpoint node { bins id[] = {[0:2]}; }
            reason: coverpoint error_kind;
            link_errors: cross detector, reason;
        endgroup
`endif

        covergroup task_cg with function sample(bit direction, bit descriptors, bit memory);
            option.per_instance = 1;
            d: coverpoint direction;
            mode: coverpoint descriptors;
            target: coverpoint memory;
            paths: cross d, mode, target;
        endgroup

        covergroup split_cg with function sample(bit direction, bit ddr_end, bit ring_end);
            option.per_instance = 1;
            channel: coverpoint direction;
            ddr_page: coverpoint ddr_end;
            ring_page: coverpoint ring_end;
            boundaries: cross channel, ddr_page, ring_page;
        endgroup

        covergroup outcome_cg with function sample(bit direction, int code);
            option.per_instance = 1;
            channel: coverpoint direction;
            status: coverpoint code {
                bins success = {0};
                bins parameter_error = {1};
                bins table_error = {2};
                bins ddr_error = {3};
                bins address_error = {6};
                bins device_error = {7};
            }
            results: cross channel, status;
        endgroup

        function new(string name, uvm_component parent);
            super.new(name,parent);
            outcome_cg = new;
            task_cg = new;
            split_cg = new;
`ifndef RB_SVT
            fault_cg = new;
`endif
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            env = rb_env::type_id::create("env",this);
        endfunction

        function void equal(string what, word_t got, word_t exp);
            if ($isunknown(got) || got !== exp)
                `uvm_fatal("VALUE",$sformatf("%s got %h expected %h",what,got,exp))
            checks++;
        endfunction

        task wr(cpu_addr_t addr, word_t data, bit [1:0] exp = 0);
            word_t value[] = '{data};
            logic [1:0] resp[];
            env.access(1,addr,INCR,value,'{4'hf},resp);
            equal($sformatf("B[%h]",addr),resp[0],exp);
        endtask

        task rd(cpu_addr_t addr, word_t exp, bit [1:0] status = 0);
            word_t value[] = new[1];
            logic [1:0] resp[];
            env.access(0,addr,INCR,value,'{},resp);
            equal($sformatf("RRESP[%h]",addr),resp[0],status);
            equal($sformatf("RDATA[%h]",addr),value[0],exp);
        endtask

        function cpu_addr_t base(direction_t ch);
            return ch == DMA_IN ? 33'h0800_0000 : 33'h1000_0000;
        endfunction

        task registers();
            for (int c=0; c<2; c++) begin
                cpu_addr_t b = base(direction_t'(c));
                for (int off=0; off<72; off+=4) rd(b+off,0);
                for (int off=0; off<72; off+=4) begin
                    case (off)
                        'h00: begin wr(b+off,'hfe); rd(b+off,0); end
                        'h10: begin wr(b+off,'1); rd(b+off,'h3f); end
                        'h14: begin wr(b+off,'1); rd(b+off,'h1ff_ffff); end
                        'h24: begin wr(b+off,'1); rd(b+off,1); end
                        'h28: begin wr(b+off,'1); rd(b+off,0); end
                        'h08,'h0c,'h18,'h2c,'h30,'h34: begin wr(b+off,'1); rd(b+off,'1); end
                        default: begin wr(b+off,'1,2); rd(b+off,0); end
                    endcase
                end
                wr(b+'h48,1,2);
                rd(b+'h48,0,2);
                wr(b+'h4000,1,2);
                rd(b+'h4000,0,2);
            end
        endtask

        task roundtrip(index_t start, int n, burst_t burst, int skip = -1, int partial = -1,
                       int rejected = -1);
            cpu_addr_t addr = {6'd3,start,2'b00};
            word_t values[] = new[n];
            word_t expected[index_t];
            bit [3:0] masks[] = new[n];
            logic [1:0] resp[];
            index_t posn[] = new[n];
            bit stopped = 0;
            foreach (values[i]) begin
                case (burst)
                    FIXED: posn[i] = start;
                    INCR:  posn[i] = start+i;
                    WRAP:  posn[i] = (start/n)*n + ((start+i)%n);
                endcase
                values[i] = $urandom;
                masks[i] = i == skip ? 0 : i == partial ? 5 : 15;
                if (!expected.exists(posn[i])) begin
                    expected[posn[i]] = 32'hcafe_4100+i;
                    io.device[posn[i]] = expected[posn[i]];
                end
                if (i == partial) stopped = 1;
                if (!stopped && masks[i] == 15) begin
                    mon.predict(CPU_REQ,{6'd3,posn[i]},1,1);
                    if (i == rejected) stopped = 1;
                    else begin
                        mon.predict(DEVICE_WR,posn[i],values[i]);
                        expected[posn[i]] = values[i];
                    end
                end
            end
            if (rejected >= 0) begin
                io.fault_word = posn[rejected];
                io.deny = 1;
            end
            env.access(1,addr,burst,values,masks,resp);
            equal("burst B",resp[0],stopped ? 2 : 0);
            mon.check_empty("burst write");
            foreach (posn[i]) begin
                mon.predict(CPU_REQ,{6'd3,posn[i]},0,1);
                if (i != rejected) mon.predict(DEVICE_RD,posn[i],expected[posn[i]]);
            end
            env.access(0,addr,burst,values,'{},resp);
            foreach (values[i]) begin
                equal("burst RRESP",resp[i],i == rejected ? 2 : 0);
                equal("burst RDATA",values[i],i == rejected ? 0 : expected[posn[i]]);
            end
            io.deny = 0;
            mon.check_empty("burst read");
        endtask

        `include "rb_dma.svh"
        `include "rb_dma_cases.svh"
        `include "rb_peer_cases.svh"
`ifndef RB_SVT
        `include "rb_cpu_cases.svh"
        `include "rb_recovery.svh"
        `include "rb_faults.svh"
`ifdef RB_TARGET_TIMEOUT
        `include "rb_timeout.svh"
`endif
`endif

        task run_phase(uvm_phase phase);
            phase.raise_objection(this);
            io = env.io;
            mon = env.mon;
            io.reset();
            registers();
            rd(0,0,2);
            mon.predict(CPU_REQ,{6'd4,25'h1000},1,1);
            wr(33'h2000_4000,32'hbefe_4523,2);
            mon.predict(CPU_REQ,{6'd4,25'h1000},0,1);
            rd(33'h2000_4000,0,2);
            mon.check_empty("missing node");
`ifndef RB_SVT
            wr(33'h1800_0102,1,2);
            rd(33'h1800_0102,0,2);
            io.s_axi_awsize = 1;
            io.s_axi_arsize = 1;
            wr(33'h1800_0100,1,2);
            rd(33'h1800_0100,0,2);
            io.s_axi_awsize = 2;
            io.s_axi_arsize = 2;
`endif
            io.delay_cycles = 2;
            roundtrip('h28,1,INCR);
            roundtrip('hfff,16,FIXED);
            roundtrip('h1000,256,INCR);
            roundtrip('h1100,$urandom_range(128,17),INCR);
            roundtrip('h44,1,FIXED);
            for (int n=2; n<=16; n*=2) roundtrip('h12ff,n,WRAP);
            roundtrip('h1400,5,INCR,1,3);
            roundtrip('h1500,5,INCR,-1,-1,2);
            dma_tests();
            dma_cases();
            peer_cases();
`ifndef RB_SVT
            cpu_cases();
            recovery_cases();
            link_cases();
`ifdef RB_TARGET_TIMEOUT
            timeout_case(DMA_IN);
            timeout_case(DMA_OUT);
`endif
`endif
            repeat (16) @(negedge io.clk);
            mon.audit();
            equal("DMA direction/mode/target",mode_hits,8'hff);
            equal("DMA first block boundaries",split_hits,8'hff);
            foreach (code_hits[c]) equal("DMA results",code_hits[c],8'hcf);
            `uvm_info("DMA_COVER",$sformatf("paths=%h result_masks=%h/%h boundaries=%h",
                mode_hits,code_hits[0],code_hits[1],split_hits),UVM_NONE)
            `uvm_info("RING_RESULT",$sformatf("checks=%0d tasks=%0d",checks,transfers),UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass
endpackage
