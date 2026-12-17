`timescale 1ns/1ps
module boundary #(parameter int N=2, TIMEOUT=20*N+20);
    logic clk=0, rst_n=0;
    logic [48:0] link [N];
    logic [N-1:0] grant, valid, wrote, fault;
    logic [1:0] status [N];
    logic [38:0] ticks [N];
    logic [31:0] written [N];
    logic [11:0] addr [N];
    logic [2:0] operation;
    logic offer;
    int writes [N];

    always #5 clk = !clk;
    for (genvar i=0; i<N; i++) begin: nodes
        node_biu #(.NODES(N),.ID(i)) dut (
            .clk, .rst_n, .ring_in(link[(i+N-1)%N]), .ring_out(link[i]),
            .cmd_valid(offer && i==N-1), .cmd_ready(grant[i]), .cmd_op(operation),
            .cmd_dst(6'd63), .cmd_addr(25'h28), .cmd_len(3'd0),
            .cmd_wdata(256'hcafe1234), .rsp_ready(1'b1), .rsp_valid(valid[i]),
            .rsp_status(status[i]), .rsp_rdata(),
            .bmi_rd_node(), .bmi_wr_node(wrote[i]), .bmi_addr_node(addr[i]),
            .bmi_wr_data_node(written[i]), .bmi_rd_data_node('0),
            .vld_reg_addr(1'b1), .vld_reg_wr_addr(1'b1),
            .bmi_rd(), .bmi_wr(), .mem_addr(), .mem_sel(), .mem_wr_data(),
            .mem_rd_data('0), .vld_mem_addr(1'b1), .vld_mem_wr_addr(1'b1),
            .dev_ack(1'b1), .dev_rsp('0), .time_ticks(ticks[i]), .link_fault(fault[i])
        );
        always @(posedge clk) begin
            if (!rst_n) writes[i] <= 0;
            else begin
                if (fault[i] || (valid[i] && (i!=N-1 || status[i]!=0)))
                    $fatal(1,"unexpected fault or response at %0d",i);
                if (wrote[i]) begin
                    if (written[i]!=32'hcafe1234 || addr[i]!=12'h028)
                        $fatal(1,"wrong broadcast data");
                    writes[i] <= writes[i]+1;
                end
            end
        end
    end

    task automatic issue(input logic [2:0] op);
        operation=op;
        offer=1;
        do @(posedge clk); while (!grant[N-1]);
        @(negedge clk);
        offer=0;
        while (!valid[N-1]) @(negedge clk);
        @(negedge clk);
    endtask
    initial begin
        repeat (3) @(negedge clk);
        rst_n=1;
        issue(2);
        issue(3);
        for(int k=0;k<N;k++) begin
            if (writes[k] != (k==N-1 ? 0 : 1) || ticks[k]!=ticks[N-1] ||
                ticks[k] != (39'hcafe1234+39'(N)+39'd1)) $fatal(1,"node %0d broadcast/sync",k);
        end
        $display("PASS N=%0d broadcast and sync from node %0d",N,N-1);
        $finish;
    end
    initial begin
        repeat (TIMEOUT) @(posedge clk);
        $fatal(1,"ring timeout");
    end
endmodule
