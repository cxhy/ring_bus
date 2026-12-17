`timescale 1ns/1ps
module known(
    input logic clk, rst_n, cmd_ready, rsp_valid, link_fault,
    input logic [48:0] ring_out,
    input logic [38:0] time_ticks,
    input logic [1:0] rsp_status,
    input logic [255:0] rsp_rdata,
    input logic bmi_rd_node, bmi_wr_node, bmi_rd, bmi_wr,
    input logic [11:0] mem_addr, bmi_addr_node,
    input logic [12:0] mem_sel,
    input logic [31:0] mem_wr_data, bmi_wr_data_node
);
    initial $display("Checking visible signals at %m");
    always @(posedge clk) if (rst_n) begin
        if ($isunknown({cmd_ready, rsp_valid, link_fault, ring_out, time_ticks,
                        bmi_rd_node, bmi_wr_node, bmi_rd, bmi_wr}))
            $fatal(1,"unknown control or ring output at %m");
        if (rsp_valid && $isunknown({rsp_status,rsp_rdata})) $fatal(1,"unknown response at %m");
        if ((bmi_rd || bmi_wr) && $isunknown({mem_sel,mem_addr})) $fatal(1,"unknown address at %m");
        if ((bmi_rd_node || bmi_wr_node) && $isunknown(bmi_addr_node)) $fatal(1,"unknown offset at %m");
        if (bmi_wr && $isunknown(mem_wr_data)) $fatal(1,"unknown data at %m");
        if (bmi_wr_node && $isunknown(bmi_wr_data_node)) $fatal(1,"unknown register write at %m");
    end
endmodule
bind node_biu known check_ports (.*);
