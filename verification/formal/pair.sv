// Two real nodes, each can issue register reads/writes to its peer.
// Request offers, write contents and completion stalls are symbolic.
module pair #(parameter bit PACKET = 0) (input clk, input [1:0] offer, wr, ready, input [31:0] data);
    reg rst_n = 0;
    always @(posedge clk) rst_n <= 1;
    wire [48:0] link [0:1];
    wire [1:0] grant, valid, fault, rd_en, wr_en;
    wire [1:0] status [0:1];
    wire [255:0] result [0:1];
    wire [31:0] write_value [0:1];
    wire [11:0] address [0:1];
    wire [1:0] accept = grant & offer;
    wire [1:0] retired = ready & valid;
    reg [1:0] pending, executed, is_write;
    reg [31:0] payload [0:1];
    reg [3:0] age [0:1];
    reg [3:0] wait_age [0:1];
    reg [1:0] stalled;
    wire [1:0] inflight = pending & ~valid;
    genvar i;
    generate for (i=0; i<2; i=i+1) begin: peers
        node_biu #(.NODES(2), .ID(i)) dut (
            .clk(clk), .rst_n(rst_n), .ring_in(link[1-i]), .ring_out(link[i]),
            .cmd_valid(offer[i]), .cmd_ready(grant[i]), .cmd_op({2'b0,wr[i]}),
            .cmd_dst(i == 0 ? 6'd1 : 6'd0), .cmd_addr(25'h24), .cmd_len(3'd0),
            .cmd_wdata({224'd0,data}), .rsp_valid(valid[i]), .rsp_ready(ready[i]),
            .rsp_status(status[i]), .rsp_rdata(result[i]),
            .bmi_rd_node(rd_en[i]), .bmi_wr_node(wr_en[i]), .bmi_addr_node(address[i]),
            .bmi_wr_data_node(write_value[i]), .bmi_rd_data_node(32'hcafe1234),
            .vld_reg_addr(1'b1), .vld_reg_wr_addr(1'b1),
            .vld_mem_addr(1'b1), .vld_mem_wr_addr(1'b1),
            .mem_rd_data(32'd0), .dev_ack(1'b1), .dev_rsp(2'b00),
            .bmi_rd(), .bmi_wr(), .mem_addr(), .mem_sel(), .mem_wr_data(),
            .time_ticks(), .link_fault(fault[i])
        );
        always @(posedge clk) begin
            if (!rst_n) begin
                pending[i] <= 0;
                executed[i] <= 0;
                age[i] <= 0;
                wait_age[i] <= 0;
                stalled[i] <= 0;
            end else begin
                stalled[i] <= valid[i] && !ready[i];
                if (accept[i]) begin
                    pending[i] <= 1;
                    is_write[i] <= wr[i];
                    payload[i] <= data;
                    executed[i] <= 0;
                end else if (retired[i]) pending[i] <= 0;
                if (rd_en[1-i] || wr_en[1-i]) executed[i] <= 1;
                age[i] <= inflight[i] ? age[i]+1'b1 : 0;
                wait_age[i] <= offer[i] && !pending[i] && !grant[i] ? wait_age[i]+1'b1 : 0;
            end
        end
        always @* if (rst_n) begin
            assert (!fault[i]);
            assert (!(accept[i] && pending[i]));
            assert (!stalled[i] || valid[i]);
            assert (age[i] < (PACKET ? 13 : 10));
            assert (wait_age[i] < 10);
            if (rd_en[1-i] || wr_en[1-i]) begin
                assert (pending[i] && !executed[i]);
                assert (address[1-i] == 12'h24);
                assert (rd_en[1-i] == !is_write[i] && wr_en[1-i] == is_write[i]);
                if (is_write[i]) assert (write_value[1-i] == payload[i]);
            end
            if (valid[i]) begin
                assert (pending[i] && executed[i] && status[i] == 0);
                assert (result[i] == (is_write[i] ? 256'd0 : 256'hcafe1234));
            end
        end
    end endgenerate
    wire [1:0] tokens = {link[0][47:45]==1,link[1][47:45]==1};
    always @* if (rst_n) begin
        // With two peers and no loopback, each non-idle flit is consumed
        // immediately. The only live link carries permission or its packet.
        if (PACKET) assert ($onehot({|link[0], |link[1]}));
        else assert ($onehot({inflight,tokens}));
    end
endmodule
