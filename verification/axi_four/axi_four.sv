`timescale 1ns/1ps
module axi_four;
    logic clk, rst_n;
    logic [32:0] s_axi_awaddr, s_axi_araddr;
    logic [31:0] s_axi_wdata;
    logic [3:0] s_axi_wstrb;
    logic s_axi_awvalid, s_axi_wvalid, s_axi_arvalid, s_axi_bready, s_axi_rready;
    logic s_axi_awready, s_axi_wready, s_axi_arready, s_axi_bvalid, s_axi_rvalid;
    logic [31:0] s_axi_rdata;
    logic [1:0] s_axi_rresp, s_axi_bresp;
    logic [63:0] m0_axi_araddr, m1_axi_awaddr;
    logic [7:0] m0_axi_arlen, m1_axi_awlen;
    logic [2:0] m0_axi_arsize, m1_axi_awsize;
    logic [1:0] m0_axi_arburst, m1_axi_awburst;
    logic m0_axi_arvalid, m0_axi_rready, m1_axi_awvalid, m1_axi_wvalid;
    logic [31:0] m1_axi_wdata;
    logic [3:0] m1_axi_wstrb;
    logic m1_axi_wlast, m1_axi_bready;
    logic m0_axi_arready, m0_axi_rvalid, m0_axi_rlast;
    logic [31:0] m0_axi_rdata;
    logic [1:0] m0_axi_rresp, m1_axi_bresp;
    logic m1_axi_awready, m1_axi_wready, m1_axi_bvalid;
    logic [1:0] irq;
    logic fault;
    logic reg_wr, reg_rd, mem_wr, mem_rd;
    logic [24:0] word_addr;
    logic [31:0] dev_wdata;
    logic [31:0] dev_rdata;

    host_tb bus (
        .cmd_valid(1'b0), .cmd_write(1'b0), .cmd_dst(6'd0), .cmd_addr(25'd0),
        .cmd_word(32'd0), .cmd_ready(), .rsp_valid(), .rsp_status(), .rsp_word(), .*
    );
    localparam logic [32:0] IN = 33'h0800_0000, OUT = 33'h1000_0000;
    localparam logic [24:0] BASE = 25'h1ff8;
    logic [31:0] memory [0:7];
    int writes, reads;
    assign dev_rdata = mem_rd ? memory[word_addr[2:0]] : 'x;

    function automatic logic [31:0] pattern(int i);
        return 32'h85fa_07c3 ^ (32'h1020_4081 * i);
    endfunction

`ifndef __ICARUS__
    property held(valid, ready, payload);
        @(posedge clk) rst_n && valid && !ready |=> !rst_n || (valid && $stable(payload));
    endproperty
    cpu_b: assert property (held(s_axi_bvalid, s_axi_bready, s_axi_bresp));
    cpu_r: assert property (held(s_axi_rvalid, s_axi_rready, {s_axi_rdata, s_axi_rresp}));
    ddr_ar: assert property (held(m0_axi_arvalid, m0_axi_arready,
        {m0_axi_araddr, m0_axi_arlen, m0_axi_arsize, m0_axi_arburst}));
    ddr_aw: assert property (held(m1_axi_awvalid, m1_axi_awready,
        {m1_axi_awaddr, m1_axi_awlen, m1_axi_awsize, m1_axi_awburst}));
    ddr_w: assert property (held(m1_axi_wvalid, m1_axi_wready,
        {m1_axi_wdata, m1_axi_wstrb, m1_axi_wlast}));
`endif

    always @(posedge clk) if (!rst_n) begin
        writes <= 0;
        reads <= 0;
    end else begin
        if ((^{irq, s_axi_awready, s_axi_wready, s_axi_arready, s_axi_bvalid,
                        s_axi_rvalid, m0_axi_arvalid, m0_axi_rready, m1_axi_awvalid,
                        m1_axi_wvalid, m1_axi_bready} === 1'bx) || fault !== 0)
            $fatal(1, "unknown AXI control or link fault");
        if (s_axi_bvalid && s_axi_bresp !== 0) $fatal(1, "bad CSR write response");
        if (s_axi_rvalid && (s_axi_rresp !== 0 || $isunknown(s_axi_rdata)))
            $fatal(1, "bad CSR read response");
        if (m0_axi_arvalid && {m0_axi_araddr, m0_axi_arlen, m0_axi_arsize, m0_axi_arburst}
            !== {64'h1_0000_4000, 8'd7, 3'd2, 2'd1}) $fatal(1, "bad DDR AR");
        if (m1_axi_awvalid && {m1_axi_awaddr, m1_axi_awlen, m1_axi_awsize, m1_axi_awburst}
            !== {64'h1_0000_8000, 8'd7, 3'd2, 2'd1}) $fatal(1, "bad DDR AW");
        if (m1_axi_wvalid && (^{m1_axi_wdata, m1_axi_wstrb, m1_axi_wlast} === 1'bx))
            $fatal(1, "unknown DDR W");
        if (reg_wr || reg_rd) $fatal(1, "unexpected register access");
        if (mem_wr) begin
            if (writes >= 8 || word_addr !== BASE + writes[24:0] || dev_wdata !== pattern(writes))
                $fatal(1, "ring write %0d address %h data %h", writes, word_addr, dev_wdata);
            memory[writes] <= dev_wdata;
            writes <= writes + 1;
        end
        if (mem_rd) begin
            if (reads >= 8 || word_addr !== BASE + reads[24:0])
                $fatal(1, "ring read %0d address %h", reads, word_addr);
            reads <= reads + 1;
        end
    end

    // Drive on falling edges and sample handshakes on rising edges.
    task automatic reset();
        rst_n = 0;
        @(negedge clk);
        if ({irq, fault, m0_axi_arvalid, m1_axi_awvalid, m1_axi_wvalid,
             s_axi_rvalid, s_axi_bvalid, reg_wr, reg_rd, mem_wr, mem_rd} !== '0)
            $fatal(1, "stale or unknown outputs after reset");
        rst_n = 1;
    endtask

    task automatic write_csr(logic [32:0] addr, logic [31:0] data);
        s_axi_awaddr = addr;
        s_axi_awvalid = 1;
        s_axi_wdata = data;
        s_axi_wstrb = '1;
        s_axi_wvalid = 1;
        fork
            begin
                do @(posedge clk); while (!s_axi_awready);
                @(negedge clk);
                s_axi_awvalid = 0;
                s_axi_awaddr = 'x;
            end
            begin
                do @(posedge clk); while (!s_axi_wready);
                @(negedge clk);
                s_axi_wvalid = 0;
                s_axi_wdata = 'x;
                s_axi_wstrb = 'x;
            end
        join
        wait (s_axi_bvalid);
        repeat (3) @(negedge clk);
        s_axi_bready = 1;
        @(negedge clk);
        s_axi_bready = 0;
    endtask

    task automatic check_csr(logic [32:0] addr, logic [31:0] expected);
        s_axi_araddr = addr;
        s_axi_arvalid = 1;
        do @(posedge clk); while (!s_axi_arready);
        @(negedge clk);
        s_axi_arvalid = 0;
        s_axi_araddr = 'x;
        wait (s_axi_rvalid);
        repeat (3) @(negedge clk);
        s_axi_rready = 1;
        @(posedge clk);
        if (s_axi_rdata !== expected) $fatal(1, "CSR %h expected %h got %h", addr, expected, s_axi_rdata);
        @(negedge clk);
        s_axi_rready = 0;
    endtask

    task automatic launch(logic [32:0] channel);
        write_csr(channel + 'h08, channel == IN ? 'h4000 : 'h8000);
        write_csr(channel + 'h0c, 1);
        write_csr(channel + 'h10, 62);
        write_csr(channel + 'h14, {7'b0, BASE});
        write_csr(channel + 'h18, 32);
        write_csr(channel + 'h24, 1);
        write_csr(channel, 1);
    endtask

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end
    initial #50000 $fatal(1, "timeout");

    initial begin
        {s_axi_awvalid, s_axi_wvalid, s_axi_arvalid, s_axi_bready, s_axi_rready} = 0;
        {m0_axi_arready, m0_axi_rvalid, m1_axi_awready, m1_axi_wready, m1_axi_bvalid} = 0;
        reset();
        launch(IN);
        wait (m0_axi_arvalid);
        repeat (4) @(negedge clk);
        reset();
        check_csr(IN + 4, 0);
        check_csr(IN + 8, 0);

        launch(IN);
        wait (m0_axi_arvalid);
        repeat (4) @(negedge clk);
        m0_axi_arready = 1;
        @(negedge clk);
        m0_axi_arready = 0;
        for (int i = 0; i < 8; i++) begin
            @(negedge clk);
            m0_axi_rvalid = 1;
            m0_axi_rresp = 0;
            m0_axi_rdata = pattern(i);
            m0_axi_rlast = (i == 7);
            do @(posedge clk); while (!m0_axi_rready);
            @(negedge clk);
            m0_axi_rvalid = 0;
            {m0_axi_rdata, m0_axi_rresp, m0_axi_rlast} = 'x;
        end
        wait (irq[0]);
        @(negedge clk);
        check_csr(IN + 4, 2);
        check_csr(IN + 'h1c, 32);
        if (writes != 8 || reads != 0) $fatal(1, "wrong IN transfer count");
        $display("IN complete at %0t", $time);

        launch(OUT);
        wait (m1_axi_awvalid && m1_axi_wvalid);
        repeat (4) @(negedge clk);
        m1_axi_awready = 1;
        @(negedge clk);
        m1_axi_awready = 0;
        repeat (3) @(negedge clk);
        reset();
        check_csr(OUT + 4, 0);
        check_csr(IN + 'h28, 0);

        launch(OUT);
        wait (m1_axi_awvalid && m1_axi_wvalid);
        repeat (4) @(negedge clk);
        m1_axi_awready = 1;
        @(negedge clk);
        m1_axi_awready = 0;
        for (int i = 0; i < 8; i++) begin
            wait (m1_axi_wvalid);
            repeat (3) @(negedge clk);
            m1_axi_wready = 1;
            @(posedge clk);
            if ({m1_axi_wdata, m1_axi_wstrb, m1_axi_wlast} !== {pattern(i), 4'hf, i == 7})
                $fatal(1, "DDR beat %0d got %h", i, m1_axi_wdata);
            @(negedge clk);
            m1_axi_wready = 0;
        end
        repeat (4) @(negedge clk);
        if (irq !== 0) $fatal(1, "early completion");
        m1_axi_bvalid = 1;
        m1_axi_bresp = 0;
        do @(posedge clk); while (!m1_axi_bready);
        @(negedge clk);
        m1_axi_bvalid = 0;
        m1_axi_bresp = 'x;
        wait (irq[1]);
        @(negedge clk);
        check_csr(OUT + 4, 2);
        check_csr(OUT + 'h1c, 32);
        if (reads != 8 || writes != 0) $fatal(1, "wrong OUT transfer count");
        $display("PASS axi_four 8 words DDR -> ring -> DDR, reset on stalled AR and W");
        $finish;
    end
endmodule
