`timescale 1ns/1ps
module writer_tb;
    bit clk, req, bad_strobe, bad_last;
    always #5 clk = ~clk;
    rb_io io(clk);
    localparam logic [63:0] BASE = 64'h3_0000_0ff0;
    localparam logic [31:0] EMPTY = 32'hdead_beef;
    logic [255:0] data;
    logic [3:0] strb;
    logic last, done, error;
    logic [2:0] len;
    logic [63:0] addr;

    axi_ring_writer writer (
        .clk, .rst_n(io.rst_n), .store_req(req), .store_addr(addr),
        .store_len(len), .store_data(data), .store_done(done), .store_error(error),
        .m1_axi_awaddr(io.m1_axi_awaddr), .m1_axi_awlen(io.m1_axi_awlen),
        .m1_axi_awsize(io.m1_axi_awsize), .m1_axi_awburst(io.m1_axi_awburst),
        .m1_axi_awvalid(io.m1_axi_awvalid), .m1_axi_awready(io.m1_axi_awready),
        .m1_axi_wdata(io.m1_axi_wdata), .m1_axi_wstrb(strb),
        .m1_axi_wlast(last), .m1_axi_wvalid(io.m1_axi_wvalid),
        .m1_axi_wready(io.m1_axi_wready), .m1_axi_bresp(io.m1_axi_bresp),
        .m1_axi_bvalid(io.m1_axi_bvalid), .m1_axi_bready(io.m1_axi_bready)
    );
    assign io.m1_axi_wstrb = bad_strobe ? 4'h7 : strb;
    assign io.m1_axi_wlast = bad_last ? !last : last;

    task automatic launch(int beats, logic [63:0] start_addr = BASE);
        addr = start_addr;
        len = beats-1;
        for (int i=0; i<beats; i++) begin
            data[32*i +: 32] = (beats == 1 ? 32'h1234_5678 : 32'h96af_3d65) ^ i;
            io.ddr[addr+4*i] = EMPTY;
        end
        req = 1;
        @(negedge clk);
        req = 0;
    endtask

    task automatic check_prefix(int count);
        for (int i=0; i<=len; i++) begin
            logic [31:0] expected = i<count ? data[32*i +: 32] : EMPTY;
            if (io.ddr[addr+4*i] !== expected)
                $fatal(1,"DDR_PREFIX prefix=%0d beat=%0d got=%h expected=%h",
                       count,i,io.ddr[addr+4*i],expected);
        end
        if (io.ddr.num() != int'(len)+1) $fatal(1,"DDR_STRAY_WRITE");
    endtask

    task automatic step(bit aw, bit w, int count);
        io.m1_axi_awready = aw;
        io.m1_axi_wready = w;
        @(posedge clk);
        if ((aw && io.m1_axi_awvalid !== 1) || (w && io.m1_axi_wvalid !== 1))
            $fatal(1,"missing handshake");
        @(negedge clk);
        io.m1_axi_awready = 0;
        io.m1_axi_wready = 0;
        check_prefix(count);
    endtask

    task automatic respond();
        repeat (2) step(0,0,int'(len)+1);
        io.m1_axi_bvalid = 1;
        @(posedge clk);
        if (done !== 1 || error !== 0) $fatal(1,"missing successful B handshake");
        @(negedge clk);
        io.m1_axi_bvalid = 0;
        io.ddr.delete();
    endtask

    initial begin
        {io.irq,io.link_fault,io.target_fault,io.ring_out,io.reg_rd,io.reg_wr,
         io.mem_rd,io.mem_wr,io.s_axi_rvalid,io.s_axi_bvalid,io.m0_axi_arvalid,
         io.m0_axi_rready} = '0;
        {io.m1_axi_awready,io.m1_axi_wready,io.m1_axi_bvalid,io.m1_axi_bresp} = '0;
        io.reset();
        launch(4);
        step(0,0,0);
        step(1,1,1);
        repeat (3) step(0,0,1);
        bad_strobe = $test$plusargs("bad_strobe");
        bad_last = $test$plusargs("bad_last");
        io.m1_axi_bvalid = $test$plusargs("early_b");
        for (int i=2; i<=4; i++) step(0,1,i);
        respond();

        launch(8,64'h4_0000_1000);
        repeat (8) step(0,1,0);
        step(1,0,8);
        respond();

        launch(4);
        step(1,0,0);
        step(0,1,1);
        step(0,1,2);
        io.reset();
        check_prefix(2);
        io.ddr.delete();

        launch(4);
        step(0,1,0);
        io.reset();
        check_prefix(0);
        io.ddr.delete();
        launch(1);
        step(1,0,0);
        step(0,1,1);
        respond();
        $display("PASS DDR_PREFIX same=4 W_first=8 reset_prefix=2 reset_unpaired=1 AW_first=1");
        $finish;
    end
    initial #10us $fatal(1,"writer timeout");
endmodule
