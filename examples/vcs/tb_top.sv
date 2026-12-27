`timescale 1ns/1ps
module tb_top;
    bit clk;
    always #5 clk = ~clk;
    rb_io io(clk);
    axi4_tb fixture (
        .peer(io),
        .clk(io.clk),
        .rst_n(io.rst_n),
        .ring_out(io.ring_out),
        .link_fault(io.link_fault),
        .irq(io.irq),
        .s_axi_awid(io.s_axi_awid),
        .s_axi_awaddr(io.s_axi_awaddr),
        .s_axi_awlen(io.s_axi_awlen),
        .s_axi_awsize(io.s_axi_awsize),
        .s_axi_awburst(io.s_axi_awburst),
        .s_axi_awlock(io.s_axi_awlock),
        .s_axi_awcache(io.s_axi_awcache),
        .s_axi_awprot(io.s_axi_awprot),
        .s_axi_awqos(io.s_axi_awqos),
        .s_axi_awregion(io.s_axi_awregion),
        .s_axi_awvalid(io.s_axi_awvalid),
        .s_axi_awready(io.s_axi_awready),
        .s_axi_wdata(io.s_axi_wdata),
        .s_axi_wstrb(io.s_axi_wstrb),
        .s_axi_wvalid(io.s_axi_wvalid),
        .s_axi_wlast(io.s_axi_wlast),
        .s_axi_wready(io.s_axi_wready),
        .s_axi_bid(io.s_axi_bid),
        .s_axi_bresp(io.s_axi_bresp),
        .s_axi_bvalid(io.s_axi_bvalid),
        .s_axi_bready(io.s_axi_bready),
        .s_axi_arid(io.s_axi_arid),
        .s_axi_araddr(io.s_axi_araddr),
        .s_axi_arlen(io.s_axi_arlen),
        .s_axi_arsize(io.s_axi_arsize),
        .s_axi_arburst(io.s_axi_arburst),
        .s_axi_arlock(io.s_axi_arlock),
        .s_axi_arcache(io.s_axi_arcache),
        .s_axi_arprot(io.s_axi_arprot),
        .s_axi_arqos(io.s_axi_arqos),
        .s_axi_arregion(io.s_axi_arregion),
        .s_axi_arvalid(io.s_axi_arvalid),
        .s_axi_arready(io.s_axi_arready),
        .s_axi_rdata(io.s_axi_rdata),
        .s_axi_rid(io.s_axi_rid),
        .s_axi_rresp(io.s_axi_rresp),
        .s_axi_rvalid(io.s_axi_rvalid),
        .s_axi_rlast(io.s_axi_rlast),
        .s_axi_rready(io.s_axi_rready),
        .m0_axi_arid(io.m0_axi_arid),
        .m0_axi_arlock(io.m0_axi_arlock),
        .m0_axi_arcache(io.m0_axi_arcache),
        .m0_axi_arqos(io.m0_axi_arqos),
        .m0_axi_arregion(io.m0_axi_arregion),
        .m0_axi_arprot(io.m0_axi_arprot),
        .m0_axi_rid(io.m0_axi_rid),
        .m0_axi_araddr(io.m0_axi_araddr),
        .m0_axi_arlen(io.m0_axi_arlen),
        .m0_axi_arsize(io.m0_axi_arsize),
        .m0_axi_arburst(io.m0_axi_arburst),
        .m0_axi_arvalid(io.m0_axi_arvalid),
        .m0_axi_arready(io.m0_axi_arready),
        .m0_axi_rdata(io.m0_axi_rdata),
        .m0_axi_rresp(io.m0_axi_rresp),
        .m0_axi_rlast(io.m0_axi_rlast),
        .m0_axi_rvalid(io.m0_axi_rvalid),
        .m0_axi_rready(io.m0_axi_rready),
        .m1_axi_awid(io.m1_axi_awid),
        .m1_axi_awlock(io.m1_axi_awlock),
        .m1_axi_awcache(io.m1_axi_awcache),
        .m1_axi_awqos(io.m1_axi_awqos),
        .m1_axi_awregion(io.m1_axi_awregion),
        .m1_axi_awprot(io.m1_axi_awprot),
        .m1_axi_bid(io.m1_axi_bid),
        .m1_axi_awaddr(io.m1_axi_awaddr),
        .m1_axi_awlen(io.m1_axi_awlen),
        .m1_axi_awsize(io.m1_axi_awsize),
        .m1_axi_awburst(io.m1_axi_awburst),
        .m1_axi_awvalid(io.m1_axi_awvalid),
        .m1_axi_awready(io.m1_axi_awready),
        .m1_axi_wdata(io.m1_axi_wdata),
        .m1_axi_wstrb(io.m1_axi_wstrb),
        .m1_axi_wlast(io.m1_axi_wlast),
        .m1_axi_wvalid(io.m1_axi_wvalid),
        .m1_axi_wready(io.m1_axi_wready),
        .m1_axi_bresp(io.m1_axi_bresp),
        .m1_axi_bvalid(io.m1_axi_bvalid),
        .m1_axi_bready(io.m1_axi_bready),
        .target_fault(io.target_fault),
        .reg_rd(io.reg_rd),
        .reg_wr(io.reg_wr),
        .mem_rd(io.mem_rd),
        .mem_wr(io.mem_wr),
        .word_addr(io.word_addr),
        .wr_data(io.wr_data),
        .rd_data(io.rd_data),
        .permitted(io.permitted),
        .ack(io.ack),
        .dev_rsp(io.dev_rsp)
    );

    localparam bit [32:0] DMA_IN = 'h08000000, DMA_OUT = 'h10000000;
    localparam bit [32:0] CSR = 'h18000014, RAM = 'h18004000;
    localparam int FIRST_WORD = 4096;

    task automatic store(input bit [32:0] addr, input logic [31:0] value);
        logic [31:0] data[];
        bit [3:0] masks[];
        logic [1:0] resp;
        data = new[1];
        masks = new[1];
        data[0] = value;
        masks[0] = 4'hf;
        io.cpu_write(addr, 1, 1, data, masks, resp);
        if (resp !== 0) $fatal(1, "BRESP=%b address=%h", resp, addr);
    endtask

    task automatic load(input bit [32:0] addr, output logic [31:0] value);
        logic [31:0] data[];
        logic [1:0] resp[];
        data = new[1];
        resp = new[1];
        io.cpu_read(addr, 1, 2, data, resp);
        if (resp[0] !== 0 || $isunknown(data[0]))
            $fatal(1, "RRESP=%b address=%h data=%h", resp[0], addr, data[0]);
        value = data[0];
    endtask

    task automatic check_word(input bit [32:0] addr, input bit [31:0] expected);
        logic [31:0] value;
        load(addr, value);
        if (value !== expected) $fatal(1, "address=%h got=%h expected=%h", addr, value, expected);
    endtask

    task automatic completion(input bit [32:0] base, input int bytes, index);
        logic [31:0] status;
        do load(base + 'h04, status); while (status == 1);
        if (status !== 2) $fatal(1, "DMA base=%h status=%h", base, status);
        check_word(base + 'h1c, bytes);
        check_word(base + 'h38, index);
    endtask

    task automatic direct(input bit [32:0] base, input int address);
        store(base + 'h08, address);
        store(base + 'h0c, 0);
        store(base + 'h10, 3);
        store(base + 'h14, FIRST_WORD);
        store(base + 'h18, 8);
        store(base, 1);
        completion(base, 8, 0);
    endtask

    task automatic run_case(input string name);
        case (name)
            "register_rw": begin
                store(CSR, 55);
                check_word(CSR, 55);
            end
            "memory_rw": begin
                store(RAM, 11);
                store(RAM + 4, 22);
                check_word(RAM, 11);
                check_word(RAM + 4, 22);
            end
            "dma_in": begin
                io.ddr['h1000] = 31;
                io.ddr['h1004] = 32;
                direct(DMA_IN, 'h1000);
                check_word(RAM, 31);
                check_word(RAM + 4, 32);
            end
            "dma_out": begin
                store(RAM, 41);
                store(RAM + 4, 42);
                direct(DMA_OUT, 'h2000);
                if (io.ddr['h2000] !== 41 || io.ddr['h2004] !== 42)
                    $fatal(1, "incorrect DMA OUT payload");
            end
            "dma_list": begin
                for (int i = 0; i < 2; i++) begin
                    int desc;
                    desc = 'h3000 + 16*i;
                    io.ddr[desc] = 'h4000 + 4*i;
                    io.ddr[desc + 4] = 0;
                    io.ddr[desc + 8] = (3 << 25) | (FIRST_WORD + i);
                    io.ddr[desc + 12] = 4;
                    io.ddr['h4000 + 4*i] = 51 + i;
                end
                store(DMA_IN + 'h2c, 'h3000);
                store(DMA_IN + 'h30, 0);
                store(DMA_IN + 'h34, 2);
                store(DMA_IN, 3);
                completion(DMA_IN, 4, 1);
                check_word(RAM, 51);
                check_word(RAM + 4, 52);
            end
            default: $fatal(1, "Unknown TEST=%s", name);
        endcase
        $display("PASS %s", name);
    endtask

    initial #1ms $fatal(1, "simulation timeout");
    initial begin
        string name;
        if (!$value$plusargs("TEST=%s", name)) name = "all";
        if ($test$plusargs("VCD")) begin
            $dumpfile("ring.vcd");
            $dumpvars(0, tb_top.fixture);
        end
`ifdef FSDB
        $fsdbDumpfile("ring.fsdb");
        $fsdbDumpvars(0, tb_top);
`endif
        io.delay_cycles = 2;
        io.reset();
        if (name == "all") begin
            run_case("register_rw");
            run_case("memory_rw");
            run_case("dma_in");
            run_case("dma_out");
            run_case("dma_list");
        end else run_case(name);
        $display("PASS ring_bus TEST=%s", name);
        $finish;
    end
endmodule
