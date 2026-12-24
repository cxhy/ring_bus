`timescale 1ns/1ps
package rb_check_pkg;
    import uvm_pkg::*;
    import uvmf_base_pkg::*;
    `include "uvm_macros.svh"
    localparam int CUT_EDGES = 32;
    localparam int FAULT_RESETS = 14;
`ifdef RB_SVT
    localparam int EXPECTED_RESETS = 2;
`elsif RB_TARGET_TIMEOUT
    localparam int EXPECTED_RESETS = 2 + 2*(CUT_EDGES+3) + FAULT_RESETS;
`else
    localparam int EXPECTED_RESETS = 2 + 2*(CUT_EDGES+2) + FAULT_RESETS;
`endif

    typedef enum { CPU_REQ, IN_REQ, OUT_REQ, DEVICE_RD, DEVICE_WR,
                   DDR_AR, DDR_R, DDR_AW, DDR_W, DDR_B, PEER_RETURN } stream_t;

    class rb_event extends uvmf_transaction_base;
        logic [63:0] addr;
        logic [31:0] data;
        logic [8:0] beats;
        logic last;
        logic [1:0] resp;

        function new(logic [63:0] addr, logic [31:0] data, logic [8:0] beats,
                     logic last, logic [1:0] resp);
            super.new("event");
            this.addr = addr;
            this.data = data;
            this.beats = beats;
            this.last = last;
            this.resp = resp;
        endfunction

        virtual function bit do_compare(uvm_object rhs, uvm_comparer comparer);
            rb_event e;
            if (!$cast(e,rhs)) return 0;
            return !$isunknown({addr,data,beats,last,resp}) &&
                   {addr,data,beats,last,resp} === {e.addr,e.data,e.beats,e.last,e.resp};
        endfunction

        virtual function string convert2string();
            return $sformatf("addr=%h data=%h beats=%0d last=%b resp=%b",addr,data,beats,last,resp);
        endfunction
    endclass

    class rb_checker extends uvm_component;
        `uvm_component_utils(rb_checker)
        virtual rb_io p;
        uvmf_in_order_scoreboard #(rb_event) sb[stream_t];
        int unsigned cpu_bursts[2][3], errors[2], resets, stalls;
        int unsigned ar_stalls, aw_stalls, w_stalls;
        int unsigned aw_first, w_first, same_edge;
        bit [1:0] seen_irq;
        int unsigned canceled[stream_t];
        bit [7:0] lengths[2];
        bit observed_mem[2][bit [24:0]];
        int unsigned block_words[2][bit [24:0]];

        covergroup cpu_cg with function sample(bit wr, bit [1:0] burst, int beats);
            option.per_instance = 1;
            direction: coverpoint wr;
            kind: coverpoint burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; }
            length: coverpoint beats { bins single = {1}; bins short_burst = {[2:15]};
                                       bins sixteen = {16}; bins longer = {[17:255]}; bins max_len = {256}; }
            op: cross direction, kind;
        endgroup

        function new(string name, uvm_component parent);
            super.new(name,parent);
            cpu_cg = new;
        endfunction

        function void build_phase(uvm_phase phase);
            stream_t s = s.first();
            super.build_phase(phase);
            if (!uvm_config_db#(virtual rb_io)::get(this,"","pins",p))
                `uvm_fatal("CONFIG","missing axi4_tb pin monitor")
            repeat (s.num()) begin
                sb[s] = new(s.name(),this);
                s = s.next();
            end
        endfunction

        function void predict(stream_t s, logic [63:0] addr = 0, logic [31:0] data = 0,
                              logic [8:0] beats = 0, logic last = 0, logic [1:0] resp = 0);
            rb_event e = new(addr,data,beats,last,resp);
            sb[s].write_expected(e);
        endfunction

        function void observe(stream_t s, logic [63:0] addr = 0, logic [31:0] data = 0,
                              logic [8:0] beats = 0, logic last = 0, logic [1:0] resp = 0);
            rb_event e = new(addr,data,beats,last,resp);
            sb[s].write_actual(e);
            if (s inside {IN_REQ,OUT_REQ}) block_words[s == OUT_REQ][addr[24:0]] = beats;
            if (s inside {DDR_AR,DDR_AW} && beats inside {[1:8]})
                lengths[s == DDR_AW][beats-1] = 1;
        endfunction

        function void check_empty(string where);
            foreach (sb[s]) if (sb[s].expected_results_q.size() != 0)
                `uvm_fatal("PENDING",$sformatf("%s %s still expects %s",where,s.name(),
                    sb[s].expected_results_q[0].convert2string()))
        endfunction

        function void cpu(bit wr, logic [1:0] burst, logic [7:0] len);
            if ($isunknown({burst,len}) || (burst == 3) != p.reserved_burst)
                `uvm_fatal("CPU","unexpected burst type")
            if (burst == 3) return;
            cpu_bursts[wr][burst]++;
            cpu_cg.sample(wr,burst,int'(len)+1);
        endfunction

        function void audit();
            check_empty("end");
            foreach (sb[s]) begin
                int unsigned n = s inside {DEVICE_WR,DDR_B} ? 1 : 0;
                if (canceled[s] != n || sb[s].match_count == 0 ||
                    sb[s].match_count+n != sb[s].transaction_count ||
                    sb[s].mismatch_count || sb[s].nothing_to_compare_against_count)
                    `uvm_fatal("BALANCE",$sformatf("%s predicted=%0d matched=%0d canceled=%0d",
                        s.name(),sb[s].transaction_count,sb[s].match_count,canceled[s]))
            end
            foreach (cpu_bursts[i,j]) if (!cpu_bursts[i][j]) `uvm_fatal("COVER","CPU burst absent")
            if (lengths[0] != '1 || lengths[1] != '1 || !errors[0] || !errors[1] ||
                resets != EXPECTED_RESETS || !stalls || seen_irq != 3) `uvm_fatal("COVER","missing pin activity")
`ifndef RB_SVT
            if (!ar_stalls || !aw_stalls || !w_stalls) `uvm_fatal("COVER","no DDR request stalls")
            if (!aw_first || !w_first || !same_edge) `uvm_fatal("COVER","missing AW/W order")
`endif
            if (aw_first + w_first + same_edge != sb[DDR_B].match_count + canceled[DDR_B])
                `uvm_fatal("BALANCE","DDR write orders do not match B responses")
            `uvm_info("DDR_ORDER",$sformatf("AW_first=%0d W_first=%0d same=%0d",
                aw_first,w_first,same_edge),UVM_NONE)
            `uvm_info("DDR_STALL",$sformatf("AR=%0d AW=%0d W=%0d",ar_stalls,aw_stalls,w_stalls),UVM_NONE)
            `uvm_info("PIN_COVER",$sformatf("DDR_lengths=%h/%h CPU_SLVERR=%0d/%0d stalls=%0d reset=%0d canceled_WR=%0d canceled_B=%0d",
                lengths[0],lengths[1],errors[0],errors[1],stalls,resets,canceled[DEVICE_WR],canceled[DDR_B]),UVM_NONE)
        endfunction

        task run_phase(uvm_phase phase);
            bit active, write_started;
            logic [48:0] flit;
            forever begin
                @(posedge p.clk);
                if (!p.rst_n) begin
                    write_started = 0;
                    if (active) begin
                        resets++;
                        foreach (sb[s]) begin
                            canceled[s] += sb[s].expected_results_q.size();
                            sb[s].flush_scoreboard();
                        end
                    end
                    active = 0;
                    continue;
                end
                active = 1;
                seen_irq |= p.irq;
                if (p.s_axi_awvalid && p.s_axi_awready) cpu(1,p.s_axi_awburst,p.s_axi_awlen);
                if (p.s_axi_arvalid && p.s_axi_arready) cpu(0,p.s_axi_arburst,p.s_axi_arlen);
                if (p.s_axi_rvalid && p.s_axi_rready && p.s_axi_rresp == 2) errors[0]++;
                if (p.s_axi_bvalid && p.s_axi_bready && p.s_axi_bresp == 2) errors[1]++;
                if ((p.mem_rd || p.mem_wr) && !p.ack) stalls++;
                flit = p.ring_out;
                if (flit[47:45] == 2) begin
                    if (flit[44:39] > 3 || flit[1:0] != 0) `uvm_fatal("RING","bad request header")
                    observe(flit[44:39] == 3 ? PEER_RETURN : stream_t'(flit[44:39]),
                            {flit[38:33],flit[26:2]},flit[32:30],
                            9'(flit[29:27])+1);
                end
                if (p.reg_rd || p.reg_wr || p.mem_rd || p.mem_wr) begin
                    bit memory = p.mem_rd || p.mem_wr;
                    bit wr = p.mem_wr || p.reg_wr;
                    if ($isunknown(p.word_addr) || (p.word_addr >= 4096) != memory)
                        `uvm_fatal("DEVICE_PORT",$sformatf("word=%h memory=%b",p.word_addr,memory))
                    if (!memory || p.ack) begin
                        observed_mem[wr][p.word_addr] = memory;
                        observe(wr ? DEVICE_WR : DEVICE_RD,p.word_addr,
                                wr ? p.wr_data : p.rd_data,0,0,memory ? p.dev_rsp : 0);
                    end
                end
                if (p.irq[1] && sb[DDR_B].expected_results_q.size())
                    `uvm_fatal("EARLY_IRQ","OUT interrupt before final B response")
                if (p.m0_axi_arvalid && !p.m0_axi_arready) ar_stalls++;
                if (p.m1_axi_awvalid && !p.m1_axi_awready) aw_stalls++;
                if (p.m1_axi_wvalid && !p.m1_axi_wready) w_stalls++;
                if (p.m0_axi_arvalid && p.m0_axi_arready)
                    observe(DDR_AR,p.m0_axi_araddr,0,9'(p.m0_axi_arlen)+1);
                if (p.m0_axi_rvalid && p.m0_axi_rready) begin
                    if (p.m0_axi_rid !== {4{p.bad_rid}}) `uvm_fatal("DDR_ID","unexpected RID")
                    observe(DDR_R,0,p.m0_axi_rdata,0,p.m0_axi_rlast,p.m0_axi_rresp);
                end
                if (!write_started) begin
                    bit aw = p.m1_axi_awvalid && p.m1_axi_awready;
                    bit w = p.m1_axi_wvalid && p.m1_axi_wready;
                    if (aw && w) same_edge++;
                    else if (aw) aw_first++;
                    else if (w) w_first++;
                    write_started = aw || w;
                end
                if (p.m1_axi_awvalid && p.m1_axi_awready)
                    observe(DDR_AW,p.m1_axi_awaddr,0,9'(p.m1_axi_awlen)+1);
                if (p.m1_axi_wvalid && p.m1_axi_wready)
                    observe(DDR_W,0,p.m1_axi_wdata,0,p.m1_axi_wlast);
                if (p.m1_axi_bvalid && p.m1_axi_bready) begin
                    if (p.m1_axi_bid !== {4{p.bad_bid}}) `uvm_fatal("DDR_ID","unexpected BID")
                    write_started = 0;
                    observe(DDR_B,0,0,0,0,p.m1_axi_bresp);
                end
            end
        endtask
    endclass
endpackage
