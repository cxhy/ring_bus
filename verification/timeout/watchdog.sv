// Two consecutive reads to the same target. The device may acknowledge at
// any cycle, including before the first request and after its deadline.
module watchdog(input clk, input ack);
    reg [5:0] cycle=0;
    wire rst_n = cycle!=0;
    wire [48:0] link [0:1];
    wire [1:0] ready, valid, fault, rd;
    wire [1:0] status [0:1];
    wire [255:0] data [0:1];
    reg [1:0] completed, age;
    reg pending, seen_ack, expired;
    wire offer = !pending && completed<2;
    for (genvar i=0; i<2; ++i) begin: nodes
        node_biu #(.NODES(2),.ID(i),.DEV_TIMEOUT_CYCLES(3)) dut (
            .clk, .rst_n, .ring_in(link[1-i]), .ring_out(link[i]),
            .cmd_valid(i==1 && offer), .cmd_ready(ready[i]), .cmd_op(3'd0),
            .cmd_dst(6'd0), .cmd_addr(25'h1000), .cmd_len(3'd0), .cmd_wdata(256'd0),
            .rsp_valid(valid[i]), .rsp_ready(1'b1), .rsp_status(status[i]), .rsp_rdata(data[i]),
            .bmi_rd_node(), .bmi_wr_node(), .bmi_addr_node(), .bmi_wr_data_node(),
            .bmi_rd_data_node(32'd0), .vld_reg_addr(1'b1), .vld_reg_wr_addr(1'b1),
            .bmi_rd(rd[i]), .bmi_wr(), .mem_addr(), .mem_sel(), .mem_wr_data(),
            .mem_rd_data(32'h76543210), .vld_mem_addr(1'b1), .vld_mem_wr_addr(1'b1),
            .dev_ack(ack), .dev_rsp(2'b00), .time_ticks(), .link_fault(fault[i])
        );
    end
    always @(posedge clk) begin
        cycle<=cycle+1'b1;
        if (!rst_n) begin
            pending<=0;
            completed<=0;
            expired<=0;
            age<=0;
            seen_ack<=0;
        end else begin
            if (offer && ready[1]) pending<=1;
            if (rd[0]) begin
                if (ack) seen_ack<=1;
                else if (age==2) expired<=1;
                else age<=age+1'b1;
            end
            if (valid[1]) begin
                pending<=0;
                completed<=completed+1'b1;
                age<=0;
                seen_ack<=0;
            end
        end
    end
    always @* if (rst_n) begin
        assert (!fault && !valid[0] && !rd[1]);
        if (rd[0]) assert (pending && !expired && !seen_ack);
        if (age!=0 && !expired && !seen_ack) assert (rd[0]);
        if (valid[1]) begin
            assert (pending && (expired || seen_ack));
            assert (status[1]==(expired ? 3 : 0));
            assert (data[1]==(expired ? 256'd0 : 256'h76543210));
        end
        if (cycle==30) assert (completed==2);
    end
endmodule
