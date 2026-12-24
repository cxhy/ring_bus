`timescale 1ns/1ps
interface ring_tap(input logic clk);
    wire rst_n, link_fault;
    wire [48:0] ring_out;
    wire [1:0] irq;
    wire reg_rd, reg_wr, mem_rd, mem_wr, ack;
    wire [1:0] dev_rsp;
    wire [24:0] word_addr;
    wire [31:0] wr_data, rd_data;

    wire m0_axi_arvalid, m0_axi_arready, m0_axi_rvalid, m0_axi_rready, m0_axi_rlast;
    wire m1_axi_awvalid, m1_axi_awready, m1_axi_wvalid, m1_axi_wready, m1_axi_wlast;
    wire m1_axi_bvalid, m1_axi_bready;
    wire [15:0] m0_axi_arid, m0_axi_rid, m1_axi_awid, m1_axi_bid;
    wire [63:0] m0_axi_araddr, m1_axi_awaddr;
    wire [7:0] m0_axi_arlen, m1_axi_awlen;
    wire [2:0] m0_axi_arsize, m1_axi_awsize;
    wire [1:0] m0_axi_arburst, m1_axi_awburst, m0_axi_rresp, m1_axi_bresp;
    wire [31:0] m0_axi_rdata, m1_axi_wdata;
    wire [3:0] m1_axi_wstrb;

    default clocking cb @(posedge clk); endclocking
    default disable iff (!rst_n);
    assert property (m0_axi_arvalid && !m0_axi_arready |=> m0_axi_arvalid &&
        $stable({m0_axi_arid,m0_axi_araddr,m0_axi_arlen,m0_axi_arsize,m0_axi_arburst}))
        else uvm_pkg::uvm_report_fatal("RB_STALL","AR changed while stalled");
    assert property (m0_axi_rvalid && !m0_axi_rready |=> m0_axi_rvalid &&
        $stable({m0_axi_rid,m0_axi_rdata,m0_axi_rresp,m0_axi_rlast}))
        else uvm_pkg::uvm_report_fatal("RB_STALL","R changed while stalled");
    assert property (m1_axi_awvalid && !m1_axi_awready |=> m1_axi_awvalid &&
        $stable({m1_axi_awid,m1_axi_awaddr,m1_axi_awlen,m1_axi_awsize,m1_axi_awburst}))
        else uvm_pkg::uvm_report_fatal("RB_STALL","AW changed while stalled");
    assert property (m1_axi_wvalid && !m1_axi_wready |=> m1_axi_wvalid &&
        $stable({m1_axi_wdata,m1_axi_wstrb,m1_axi_wlast}))
        else uvm_pkg::uvm_report_fatal("RB_STALL","W changed while stalled");
    assert property (m1_axi_bvalid && !m1_axi_bready |=> m1_axi_bvalid &&
        $stable({m1_axi_bid,m1_axi_bresp}))
        else uvm_pkg::uvm_report_fatal("RB_STALL","B changed while stalled");
endinterface

package ring_observer_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    typedef enum logic [3:0] { CPU_REQ, IN_REQ, OUT_REQ, DEVICE_RD, DEVICE_WR,
        DDR_AR, DDR_R, DDR_AW, DDR_W, DDR_B, PEER_RETURN, RESET } stream_t;
    typedef struct packed {
        stream_t stream;
        logic [63:0] addr;
        logic [31:0] data;
        logic [8:0] beats;
        logic last;
        logic [1:0] resp;
    } ring_event;

    class ring_monitor extends uvm_monitor;
        `uvm_component_utils(ring_monitor)
        virtual ring_tap tap;
        uvm_analysis_port #(ring_event) ap;
        bit coverage_enabled = 1;
        bit expected_link_fault;
        int unsigned observed[12];
        local int unsigned read_left, write_len, written;
        local bit got_last;

        covergroup transfers with function sample(stream_t s, int unsigned words);
            option.per_instance = 1;
            events: coverpoint s;
            read_words: coverpoint words iff (s == DDR_AR) { bins count[] = {[1:8]}; }
            write_words: coverpoint words iff (s == DDR_AW) { bins count[] = {[1:8]}; }
        endgroup

        function new(string name, uvm_component parent);
            super.new(name,parent);
            ap = new("ap",this);
            transfers = new;
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ring_tap)::get(this,"","tap",tap) || tap == null)
                `uvm_fatal("RB_TAP","missing ring_tap")
        endfunction

        local function void emit(stream_t s, logic [63:0] addr=0, logic [31:0] data=0,
                                 logic [8:0] beats=0, logic last=0, logic [1:0] resp=0);
            ring_event e = '{s,addr,data,beats,last,resp};
            if ($isunknown(e)) `uvm_fatal("RB_UNKNOWN",s.name())
            observed[s]++;
            if (coverage_enabled) transfers.sample(s,beats);
            ap.write(e);
        endfunction

        local function void sample_target();
            logic [48:0] f = tap.ring_out;
            logic mem = tap.mem_rd || tap.mem_wr;
            logic wr = tap.reg_wr || tap.mem_wr;
            if (^f !== 1'b0 || tap.link_fault !== expected_link_fault)
                `uvm_fatal("RB_LINK",$sformatf("flit=%h fault=%b",f,tap.link_fault))
            if (f[47:45] == 2) begin
                if (f[1:0] != 0 || f[32:30] > 1 || f[44:39] == 63 ||
                    f[38:33] == 63 || f[44:39] == f[38:33] ||
                    (f[26:14] == 0 && f[29:27] != 0) || int'(f[13:2])+f[29:27] >= 4096)
                    `uvm_fatal("RB_HEADER",$sformatf("REQ=%h",f))
                emit(f[44:39] > 2 ? PEER_RETURN : stream_t'(f[44:39]),
                     {f[38:33],f[26:2]},f[32:30],9'(f[29:27])+1);
            end
            if (!$onehot0({tap.reg_rd,tap.reg_wr,tap.mem_rd,tap.mem_wr}))
                `uvm_fatal("RB_PORT","simultaneous device strobes")
            if (mem || tap.reg_rd || tap.reg_wr) begin
                if ($isunknown(tap.word_addr) || (tap.word_addr >= 4096) != mem ||
                    (mem && $isunknown(tap.ack)))
                    `uvm_fatal("RB_PORT",$sformatf("word=%h memory=%b",tap.word_addr,mem))
                if (!mem || tap.ack)
                    emit(wr ? DEVICE_WR : DEVICE_RD,tap.word_addr,
                         wr ? tap.wr_data : tap.rd_data,0,0,mem ? tap.dev_rsp : 0);
            end
        endfunction

        local function void sample_ddr();
            if (tap.m0_axi_rvalid) begin
                if (!read_left || tap.m0_axi_rid !== 0 || tap.m0_axi_rlast !== (read_left == 1))
                    `uvm_fatal("RB_DDR_R",$sformatf("left=%0d RID=%h LAST=%b",read_left,
                               tap.m0_axi_rid,tap.m0_axi_rlast))
                if (tap.m0_axi_rready) begin
                    emit(DDR_R,0,tap.m0_axi_rdata,0,tap.m0_axi_rlast,tap.m0_axi_rresp);
                    read_left--;
                end
            end
            if (tap.m0_axi_arvalid && tap.m0_axi_arready) begin
                if ($isunknown({tap.m0_axi_arlen,tap.m0_axi_araddr}))
                    `uvm_fatal("RB_DDR_AR","unknown ARLEN or ARADDR")
                if (read_left || tap.m0_axi_arid !== 0 || tap.m0_axi_arburst !== 1 ||
                    tap.m0_axi_arsize !== 2 || tap.m0_axi_arlen > 7 || tap.m0_axi_araddr[1:0] != 0 ||
                    int'(tap.m0_axi_araddr[11:0])+4*tap.m0_axi_arlen >= 4096)
                    `uvm_fatal("RB_DDR_AR","unexpected read burst")
                read_left = 1+tap.m0_axi_arlen;
                emit(DDR_AR,tap.m0_axi_araddr,0,read_left);
            end

            if (tap.irq[1] && (write_len || written || tap.m1_axi_awvalid || tap.m1_axi_wvalid))
                `uvm_fatal("RB_EARLY_IRQ","OUT IRQ before B handshake")
            if (tap.m1_axi_bvalid) begin
                if (!write_len || !got_last || tap.m1_axi_bid !== 0)
                    `uvm_fatal("RB_DDR_B","B before AW and final W, or invalid BID")
                if (tap.m1_axi_bready) begin
                    emit(DDR_B,0,0,0,0,tap.m1_axi_bresp);
                    write_len = 0;
                    written = 0;
                    got_last = 0;
                end
            end
            if (tap.m1_axi_awvalid && tap.m1_axi_awready) begin
                if ($isunknown({tap.m1_axi_awlen,tap.m1_axi_awaddr}))
                    `uvm_fatal("RB_DDR_AW","unknown AWLEN or AWADDR")
                if (write_len || tap.m1_axi_awid !== 0 || tap.m1_axi_awburst !== 1 ||
                    tap.m1_axi_awsize !== 2 || tap.m1_axi_awlen > 7 || tap.m1_axi_awaddr[1:0] != 0 ||
                    int'(tap.m1_axi_awaddr[11:0])+4*tap.m1_axi_awlen >= 4096)
                    `uvm_fatal("RB_DDR_AW","unexpected write burst")
                write_len = 1+tap.m1_axi_awlen;
                emit(DDR_AW,tap.m1_axi_awaddr,0,write_len);
            end
            if (tap.m1_axi_wvalid && tap.m1_axi_wready) begin
                if (tap.m1_axi_wstrb !== 4'hf || got_last || (written == 7 && !tap.m1_axi_wlast))
                    `uvm_fatal("RB_DDR_W","bad WSTRB or W after final beat")
                written++;
                got_last = tap.m1_axi_wlast;
                emit(DDR_W,0,tap.m1_axi_wdata,0,tap.m1_axi_wlast);
            end
            if (write_len && (written > write_len || got_last != (written == write_len)))
                `uvm_fatal("RB_DDR_W","WLAST disagrees with AWLEN")
        endfunction

        task run_phase(uvm_phase phase);
            bit active;
            forever begin
                @(posedge tap.clk);
                if ($isunknown(tap.rst_n)) `uvm_fatal("RB_RESET","unknown reset")
                if (!tap.rst_n) begin
                    read_left = 0;
                    write_len = 0;
                    written = 0;
                    got_last = 0;
                    if (active) emit(RESET);
                    active = 0;
                    continue;
                end
                active = 1;
                if ($isunknown({tap.reg_rd,tap.reg_wr,tap.mem_rd,tap.mem_wr,tap.irq,
                    tap.m0_axi_arvalid,tap.m0_axi_arready,tap.m0_axi_rvalid,tap.m0_axi_rready,
                    tap.m1_axi_awvalid,tap.m1_axi_awready,tap.m1_axi_wvalid,tap.m1_axi_wready,
                    tap.m1_axi_bvalid,tap.m1_axi_bready}))
                    `uvm_fatal("RB_UNKNOWN","unknown strobe or handshake")
                sample_target();
                sample_ddr();
            end
        endtask
    endclass

    class ring_scoreboard extends uvm_component;
        `uvm_component_utils(ring_scoreboard)
        uvm_analysis_imp #(ring_event,ring_scoreboard) actual;
        bit [10:0] enable = '1;
        int unsigned predicted[11], matched[11], canceled[11], ignored[11];
        local ring_event pending[11][$];
        local int unsigned budget[11];

        function new(string name, uvm_component parent);
            super.new(name,parent);
            actual = new("actual",this);
        endfunction

        function void predict(stream_t s, logic [63:0] addr=0, logic [31:0] data=0,
                              logic [8:0] beats=0, logic last=0, logic [1:0] resp=0);
            ring_event e = '{s,addr,data,beats,last,resp};
            if ($isunknown(e) || s >= RESET || !enable[s])
                `uvm_fatal("RB_PREDICT","invalid or disabled prediction")
            pending[s].push_back(e);
            predicted[s]++;
        endfunction

        function void cancel_on_reset(stream_t s, int unsigned n);
            if ($isunknown(s) || s >= RESET || !enable[s] || !n || budget[s])
                `uvm_fatal("RB_CANCEL","invalid cancellation request")
            budget[s] = n;
        endfunction

        function void write(ring_event e);
            stream_t s = e.stream;
            ring_event exp;
            if ($isunknown(e) || s > RESET)
                `uvm_fatal("RB_UNKNOWN","invalid observed event")
            if (s == RESET) begin
                foreach (pending[i]) begin
                    if (pending[i].size() != budget[i])
                        `uvm_fatal("RB_CANCEL",$sformatf("stream=%0d pending=%0d allowed=%0d",
                            i,pending[i].size(),budget[i]))
                    canceled[i] += budget[i];
                    budget[i] = 0;
                    pending[i].delete();
                end
                return;
            end
            if (!enable[s]) begin
                ignored[s]++;
                return;
            end
            if (!pending[s].size()) `uvm_fatal("RB_UNEXPECTED",s.name())
            exp = pending[s].pop_front();
            if (e !== exp)
                `uvm_fatal("RB_MISMATCH",$sformatf("%s index=%0d expected=%p actual=%p",
                           s.name(),matched[s]+canceled[s],exp,e))
            matched[s]++;
        endfunction

        function void check_empty();
            foreach (pending[i]) begin
                if (pending[i].size() || budget[i] || predicted[i] != matched[i]+canceled[i])
                    `uvm_fatal("RB_PENDING",$sformatf("stream=%0d pending=%0d cancel_budget=%0d",
                        i,pending[i].size(),budget[i]))
            end
        endfunction

        function void check_phase(uvm_phase phase);
            super.check_phase(phase);
            check_empty();
        endfunction

        function void report_phase(uvm_phase phase);
            super.report_phase(phase);
            foreach (matched[i]) begin
                stream_t s = stream_t'(i);
                `uvm_info("RB_STREAM",$sformatf("%s predicted=%0d matched=%0d canceled=%0d ignored=%0d",
                    s.name(),predicted[i],matched[i],canceled[i],ignored[i]),UVM_LOW)
            end
        endfunction
    endclass
endpackage
