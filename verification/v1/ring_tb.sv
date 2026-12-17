`timescale 1ns/1ps
module ring_tb (
    input logic clk, rst_n,
    input logic inject,
    input logic [48:0] fault_flit,
    output logic [48:0] ring_out [3],
    input logic cmd_valid [3],
    output logic cmd_ready [3],
    input logic [2:0] cmd_op [3],
    input logic [5:0] cmd_dst [3],
    input logic [24:0] cmd_addr [3],
    input logic [2:0] cmd_len [3],
    input logic [255:0] cmd_wdata [3],
    output logic rsp_valid [3],
    input logic rsp_ready [3],
    output logic [1:0] rsp_status [3],
    output logic [255:0] rsp_rdata [3],
    output logic bmi_rd_node [3], bmi_wr_node [3],
    output logic [11:0] bmi_addr_node [3],
    output logic [31:0] bmi_wr_data_node [3],
    input logic [31:0] bmi_rd_data_node [3],
    input logic vld_reg_addr [3], vld_reg_wr_addr [3],
    output logic bmi_rd [3], bmi_wr [3],
    output logic [11:0] mem_addr [3],
    output logic [12:0] mem_sel [3],
    output logic [31:0] mem_wr_data [3],
    input logic [31:0] mem_rd_data [3],
    input logic vld_mem_addr [3], vld_mem_wr_addr [3],
    input logic dev_ack [3],
    input logic [1:0] dev_rsp [3],
    output logic [38:0] time_ticks [3],
    output logic link_fault [3]
);
    for (genvar i = 0; i < 3; i++) begin : nodes
        wire [292:0] command = {cmd_op[i], cmd_dst[i], cmd_addr[i], cmd_len[i], cmd_wdata[i]};
        wire [257:0] response = {rsp_status[i], rsp_rdata[i]};
        logic stalled_cmd, stalled_rsp;
        logic [292:0] saved_cmd;
        logic [257:0] saved_rsp;
        always_ff @(posedge clk) begin
            if (rst_n) begin
                if (stalled_cmd) assert (cmd_valid[i] && command == saved_cmd)
                    else $fatal(1, "node %0d changed a blocked command", i);
                if (stalled_rsp) assert (rsp_valid[i] && response == saved_rsp)
                    else $fatal(1, "node %0d changed a blocked response", i);
                assert ($onehot0({bmi_rd[i],bmi_wr[i],bmi_rd_node[i],bmi_wr_node[i]}));
            end
            stalled_cmd <= rst_n && cmd_valid[i] && !cmd_ready[i];
            stalled_rsp <= rst_n && rsp_valid[i] && !rsp_ready[i];
            saved_cmd <= command;
            saved_rsp <= response;
        end

        node_biu #(.NODES(3), .ID(i)) dut (
            .clk, .rst_n,
            .ring_in(i == 1 && inject ? fault_flit : ring_out[(i+2)%3]),
            .ring_out(ring_out[i]),
            .cmd_valid(cmd_valid[i]), .cmd_ready(cmd_ready[i]), .cmd_op(cmd_op[i]),
            .cmd_dst(cmd_dst[i]), .cmd_addr(cmd_addr[i]), .cmd_len(cmd_len[i]),
            .cmd_wdata(cmd_wdata[i]), .rsp_valid(rsp_valid[i]), .rsp_ready(rsp_ready[i]),
            .rsp_status(rsp_status[i]), .rsp_rdata(rsp_rdata[i]),
            .bmi_rd_node(bmi_rd_node[i]), .bmi_wr_node(bmi_wr_node[i]),
            .bmi_addr_node(bmi_addr_node[i]), .bmi_wr_data_node(bmi_wr_data_node[i]),
            .bmi_rd_data_node(bmi_rd_data_node[i]),
            .vld_reg_addr(vld_reg_addr[i]), .vld_reg_wr_addr(vld_reg_wr_addr[i]),
            .bmi_rd(bmi_rd[i]), .bmi_wr(bmi_wr[i]), .mem_addr(mem_addr[i]),
            .mem_sel(mem_sel[i]), .mem_wr_data(mem_wr_data[i]), .mem_rd_data(mem_rd_data[i]),
            .vld_mem_addr(vld_mem_addr[i]), .vld_mem_wr_addr(vld_mem_wr_addr[i]),
            .dev_ack(dev_ack[i]), .dev_rsp(dev_rsp[i]),
            .time_ticks(time_ticks[i]), .link_fault(link_fault[i])
        );
    end
endmodule
