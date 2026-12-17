// Node 2 never acknowledges node 1's Memory write. Node 0 offers a
// register read only after seeing that write. Node 2 may also request a
// register read at an arbitrary time and stall its own response.
module blocked(input clk, input start_peer, take_peer, input [31:0] data);
    reg [4:0] cycle = 0;
    wire rst_n = cycle != 0;
    wire [48:0] link [0:2];
    wire [2:0] grant, valid, fault, mem_write, reg_read, mem_read, reg_write;
    wire [1:0] status [0:2];
    wire [255:0] result [0:2];
    wire [31:0] write_value [0:2];
    wire [11:0] address [0:2];
    wire [12:0] sel [0:2];
    reg [2:0] accepted;
    reg peer, waiting, read_seen, finished;
    reg [31:0] saved;
    wire [2:0] offer = {peer, 1'b1, mem_write[2]} & ~accepted;
    always @(posedge clk) begin
        cycle <= cycle + 1'b1;
        if (!rst_n) begin
            accepted <= 0;
            waiting <= 0;
            peer <= 0;
            read_seen <= 0;
            finished <= 0;
        end else begin
            accepted <= accepted | (grant & offer);
            peer <= peer | start_peer;
            if (offer[1] && grant[1]) saved <= data;
            if (mem_write[2]) waiting <= 1;
            if (reg_read[1]) read_seen <= 1;
            if (valid[0]) finished <= 1;
        end
    end
    genvar i;
    generate for (i=0; i<3; i=i+1) begin: peers
        node_biu #(.NODES(3), .ID(i)) dut (
            .clk(clk), .rst_n(rst_n), .ring_in(link[(i+2)%3]), .ring_out(link[i]),
            .cmd_valid(offer[i]), .cmd_ready(grant[i]), .cmd_op(i==1 ? 3'd1 : 3'd0),
            .cmd_dst(6'((i+1)%3)), .cmd_addr(i==1 ? 25'h1007 : 25'h28), .cmd_len(3'd0),
            .cmd_wdata({224'd0,data}), .rsp_valid(valid[i]), .rsp_ready(i!=2 || take_peer),
            .rsp_status(status[i]), .rsp_rdata(result[i]),
            .bmi_rd_node(reg_read[i]), .bmi_wr_node(reg_write[i]), .bmi_addr_node(),
            .bmi_wr_data_node(), .bmi_rd_data_node(i==1 ? 32'h12345678 : 32'd0),
            .vld_reg_addr(1'b1), .vld_reg_wr_addr(1'b1),
            .vld_mem_addr(1'b1), .vld_mem_wr_addr(1'b1),
            .mem_rd_data(32'd0), .dev_ack(1'b0), .dev_rsp(2'b00),
            .bmi_rd(mem_read[i]), .bmi_wr(mem_write[i]), .mem_addr(address[i]),
            .mem_sel(sel[i]), .mem_wr_data(write_value[i]), .time_ticks(), .link_fault(fault[i])
        );
    end endgenerate
    always @* if (rst_n) begin
        assert (!fault && !valid[1] && !reg_write && !mem_read && !mem_write[1:0]);
        assert (!waiting || mem_write[2]);
        if (mem_write[2]) begin
            assert (accepted[1] && write_value[2] == saved);
            assert (address[2]==7 && sel[2]==1);
        end
        if (reg_read[1]) assert (accepted[0] && !read_seen);
        if (valid[0]) assert (read_seen && !finished && status[0]==0 && result[0]==256'h12345678);
        if (cycle==24) assert (waiting && finished);
    end
endmodule
