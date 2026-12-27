`timescale 1ns/1ps
module timing;
    localparam logic [2:0] READ = 3'd0, WRITE = 3'd1;
    localparam logic [1:0] OK = 2'd0;
    localparam logic [63:0] PAIR = {32'd22, 32'd11};

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = !clk;

    logic [48:0] to_target, to_source;
    logic source_fault, target_fault;
    logic cmd_valid = 1'b0, cmd_ready, rsp_valid, rsp_ready = 0;
    logic [2:0] cmd_op, cmd_len;
    logic [24:0] cmd_addr;
    logic [255:0] cmd_wdata, rsp_rdata;
    logic [1:0] rsp_status;

    node_biu #(.NODES(4), .ID(0)) source (
        .clk, .rst_n, .ring_in(to_source), .ring_out(to_target),
        .cmd_valid, .cmd_ready, .cmd_dst(6'd3), .cmd_op, .cmd_len, .cmd_addr, .cmd_wdata,
        .rsp_valid, .rsp_ready, .rsp_status, .rsp_rdata,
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
        .rsp_valid(), .rsp_ready, .rsp_status(), .rsp_rdata(),
        .bmi_rd_node, .bmi_wr_node, .bmi_addr_node, .bmi_wr_data_node, .bmi_rd_data_node,
        .vld_reg_addr, .vld_reg_wr_addr,
        .bmi_rd, .bmi_wr, .mem_sel, .mem_addr, .mem_wr_data, .mem_rd_data,
        .vld_mem_addr, .vld_mem_wr_addr, .dev_ack, .dev_rsp,
        .time_ticks(), .link_fault(target_fault)
    );
    device peripheral (.*);

    int cycle, writes, reads;
    always @(posedge clk) if (rst_n) begin
        if (source_fault || target_fault) $fatal(1, "link fault");
        if (bmi_wr && dev_ack) writes++;
        if (bmi_rd && dev_ack) reads++;
        $display("EDGE %0d %b %b %b %b %h %b %b %0d %0d %0d %b %b %0d %0d %0d %b %0d",
                 cycle, cmd_valid, cmd_ready, rsp_valid, rsp_ready, rsp_rdata[63:0],
                 bmi_wr_node, bmi_rd_node, bmi_addr_node, bmi_wr_data_node, bmi_rd_data_node,
                 bmi_wr, bmi_rd, mem_addr, mem_wr_data, mem_rd_data, dev_ack, dev_rsp);
        cycle++;
    end

    task automatic transfer(input logic [2:0] op, input logic [24:0] addr,
                            input logic [63:0] data, input logic [63:0] expected);
        @(negedge clk);
        cmd_valid = 1;
        cmd_op = op;
        cmd_addr = addr;
        cmd_len = addr == 4096 ? 3'd1 : 3'd0;
        cmd_wdata = {192'd0, data};
        do @(posedge clk); while (!cmd_ready);
        @(negedge clk);
        cmd_valid = 0;
        if (addr == 4096) begin
            wait (bmi_rd || bmi_wr);
            repeat (op == WRITE ? 3 : 2) begin
                @(posedge clk);
                if (dev_ack || mem_sel != 1 || mem_addr != 0 ||
                    (op == WRITE ? (!bmi_wr || mem_wr_data != 11) : !bmi_rd))
                    $fatal(1, "request changed while stalled");
            end
            @(negedge clk);
            mem_ready = 1;
            for (int i = 0; i < 2; i++) begin
                @(posedge clk);
                if (!dev_ack || dev_rsp != 0 || mem_addr != i[11:0] ||
                    (op == WRITE ? !bmi_wr : !bmi_rd))
                    $fatal(1, "missing beat %0d", i);
            end
            @(negedge clk);
            mem_ready = 0;
        end
        wait (rsp_valid);
        repeat (2) begin
            @(posedge clk);
            if (!rsp_valid || rsp_status !== OK || rsp_rdata !== {192'd0, expected})
                $fatal(1, "bad stalled response at word %0d", addr);
        end
        @(negedge clk);
        rsp_ready = 1;
        @(posedge clk);
        if (!rsp_valid || rsp_status !== OK || rsp_rdata !== {192'd0, expected})
            $fatal(1, "bad response handshake");
        @(negedge clk);
        rsp_ready = 0;
    endtask

    initial begin
        repeat (250) @(posedge clk);
        $fatal(1, "timeout");
    end

    bit passed;
    initial begin
        $display("cycle cmd_valid cmd_ready rsp_valid rsp_ready rsp_data_hex csr_wr csr_rd csr_addr csr_wdata csr_rdata mem_wr mem_rd mem_addr mem_wdata mem_rdata ack status");
        repeat (2) @(negedge clk);
        rst_n = 1;
        transfer(WRITE, 5, 55, 0);
        transfer(READ, 5, 0, 55);
        transfer(WRITE, 4096, PAIR, 0);
        transfer(READ, 4096, 0, PAIR);
        if (writes != 2 || reads != 2) $fatal(1, "unexpected RAM beat count");
        passed = 1;
        $finish;
    end
    final if (passed) $display("PASS timing CSR=55 RAM=11/22 response_stall=2");
endmodule
