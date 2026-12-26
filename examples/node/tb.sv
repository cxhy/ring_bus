`timescale 1ns/1ps
module tb;
    localparam logic [2:0] READ = 3'd0, WRITE = 3'd1;
    localparam logic [1:0] OK = 2'd0, DENIED = 2'd2;
    localparam logic [63:0] PAIR = {32'd22, 32'd11};

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = !clk;

    logic [48:0] to_target, to_source;
    logic source_fault, target_fault;
    logic cmd_valid = 1'b0, cmd_ready, rsp_valid;
    logic [2:0] cmd_op, cmd_len;
    logic [24:0] cmd_addr;
    logic [255:0] cmd_wdata, rsp_rdata;
    logic [1:0] rsp_status;

    node_biu #(.NODES(4), .ID(0)) source (
        .clk, .rst_n, .ring_in(to_source), .ring_out(to_target),
        .cmd_valid, .cmd_ready, .cmd_dst(6'd3), .cmd_op, .cmd_len, .cmd_addr, .cmd_wdata,
        .rsp_valid, .rsp_ready(1'b1), .rsp_status, .rsp_rdata,
        .bmi_rd_node(), .bmi_wr_node(), .bmi_addr_node(), .bmi_wr_data_node(),
        .bmi_rd_data_node(32'd0), .vld_reg_addr(1'b0), .vld_reg_wr_addr(1'b0),
        .bmi_rd(), .bmi_wr(), .mem_sel(), .mem_addr(), .mem_wr_data(),
        .mem_rd_data(32'd0), .vld_mem_addr(1'b0), .vld_mem_wr_addr(1'b0),
        .dev_ack(1'b0), .dev_rsp(2'd0), .time_ticks(), .link_fault(source_fault)
    );

    logic bmi_rd_node, bmi_wr_node, vld_reg_addr, vld_reg_wr_addr;
    logic bmi_rd, bmi_wr, vld_mem_addr, vld_mem_wr_addr, dev_ack;
    logic [11:0] bmi_addr_node, mem_addr;
    logic [12:0] mem_sel;
    logic [31:0] bmi_wr_data_node, bmi_rd_data_node, mem_wr_data, mem_rd_data;
    logic [1:0] dev_rsp;
    logic mem_ready = 1'b0;

    node_biu #(.NODES(4), .ID(3)) target (
        .clk, .rst_n, .ring_in(to_target), .ring_out(to_source),
        .cmd_valid(1'b0), .cmd_ready(), .cmd_dst(6'd0), .cmd_op(3'd0),
        .cmd_len(3'd0), .cmd_addr(25'd0), .cmd_wdata(256'd0),
        .rsp_valid(), .rsp_ready(1'b1), .rsp_status(), .rsp_rdata(),
        .bmi_rd_node, .bmi_wr_node, .bmi_addr_node, .bmi_wr_data_node, .bmi_rd_data_node,
        .vld_reg_addr, .vld_reg_wr_addr,
        .bmi_rd, .bmi_wr, .mem_sel, .mem_addr, .mem_wr_data, .mem_rd_data,
        .vld_mem_addr, .vld_mem_wr_addr, .dev_ack, .dev_rsp,
        .time_ticks(), .link_fault(target_fault)
    );
    device peripheral (.*);

    task automatic send(input logic [2:0] op, input logic [24:0] addr,
                        input logic [2:0] len, input logic [63:0] data);
        @(negedge clk);
        cmd_valid = 1'b1;
        cmd_op = op;
        cmd_addr = addr;
        cmd_len = len;
        cmd_wdata = {192'd0, data};
        do @(posedge clk); while (!cmd_ready);
        @(negedge clk);
        cmd_valid = 1'b0;
    endtask

    task automatic receive(input logic [1:0] status, input logic [63:0] data);
        do begin
            @(posedge clk);
            if (status == DENIED && (bmi_rd_node || bmi_wr_node || bmi_rd || bmi_wr))
                $fatal(1, "device enabled on denied request at word %0d", cmd_addr);
        end while (!rsp_valid);
        if (rsp_status !== status || rsp_rdata !== {192'd0, data})
            $fatal(1, "word %0d: status=%0d data=%h, expected %0d %h",
                   cmd_addr, rsp_status, rsp_rdata, status, data);
    endtask

    int csr_writes = 0, ram_writes = 0;
    always @(posedge clk) if (rst_n) begin
        if (source_fault || target_fault) $fatal(1, "link_fault");
        if (bmi_wr_node) csr_writes++;
        if (bmi_wr && dev_ack) ram_writes++;
    end

    initial begin
        repeat (300) @(posedge clk);
        $fatal(1, "timeout at word %0d", cmd_addr);
    end

    bit passed;
    logic [31:0] csr_value;
    logic [63:0] ram_values;
    initial begin
        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        send(WRITE, 25'd5, 3'd0, 64'd55);
        receive(OK, 64'd0);
        send(READ, 25'd5, 3'd0, 64'd0);
        receive(OK, 64'd55);

        send(WRITE, 25'd4096, 3'd1, PAIR);
        wait (bmi_wr);
        for (int i = 0; i < 5; i++) begin
            @(negedge clk);
            mem_ready = i >= 3;
            @(posedge clk);
            $display("E+%0d bmi_wr=%b mem_sel=%0d mem_addr=%0d mem_wr_data=%0d dev_ack=%b",
                     i, bmi_wr, mem_sel, mem_addr, mem_wr_data, dev_ack);
            if (!bmi_wr || dev_ack !== (i >= 3) || mem_sel !== 13'd1 ||
                mem_addr !== (i == 4 ? 12'd1 : 12'd0) ||
                mem_wr_data !== (i == 4 ? 32'd22 : 32'd11))
                $fatal(1, "unexpected RAM write signals at E+%0d", i);
        end
        receive(OK, 64'd0);

        send(WRITE, 25'd4098, 3'd0, 64'd33);
        receive(DENIED, 64'd0);
        send(WRITE, 25'd4097, 3'd1, {32'd44, 32'd33});
        receive(DENIED, 64'd0);
        send(READ, 25'd4098, 3'd0, 64'd0);
        receive(DENIED, 64'd0);
        send(READ, 25'd4096, 3'd1, 64'd0);
        receive(OK, PAIR);

        @(negedge clk);
        mem_ready = 1'b0;
        send(WRITE, 25'd4096, 3'd0, 64'd99);
        do @(posedge clk); while (!bmi_wr);
        if (dev_ack) $fatal(1, "write acknowledged before reset");
        @(negedge clk);
        rst_n = 1'b0;
        @(negedge clk);
        rst_n = 1'b1;
        mem_ready = 1'b1;

        send(READ, 25'd5, 3'd0, 64'd0);
        receive(OK, 64'd55);
        csr_value = rsp_rdata[31:0];
        send(READ, 25'd4096, 3'd1, 64'd0);
        receive(OK, PAIR);
        ram_values = rsp_rdata[63:0];
        if (csr_writes != 1 || ram_writes != 2)
            $fatal(1, "write counts CSR=%0d RAM=%0d", csr_writes, ram_writes);
        passed = 1'b1;
        $finish;
    end
    final if (passed)
        $display("PASS node CSR=%0d RAM=%0d/%0d hole=denied reset=retained",
                 csr_value, ram_values[31:0], ram_values[63:32]);
endmodule
