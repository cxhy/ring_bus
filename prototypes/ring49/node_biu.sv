`timescale 1ns/1ps
module node_biu #(
    parameter int NODES = 3,
    parameter int ID = 0
) (
    input logic clk, rst_n,
    input logic [48:0] ring_in,
    output logic [48:0] ring_out,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [2:0] cmd_op,
    input logic [5:0] cmd_dst,
    input logic [24:0] cmd_addr,
    input logic [2:0] cmd_len,
    input logic [255:0] cmd_wdata,
    output logic rsp_valid,
    input logic rsp_ready,
    output logic [1:0] rsp_status,
    output logic [255:0] rsp_rdata,
    output logic bmi_rd_node, bmi_wr_node,
    output logic [11:0] bmi_addr_node,
    output logic [31:0] bmi_wr_data_node,
    input logic [31:0] bmi_rd_data_node,
    input logic vld_reg_addr, vld_reg_wr_addr,
    output logic bmi_rd, bmi_wr,
    output logic [11:0] mem_addr,
    output logic [12:0] mem_sel,
    output logic [31:0] mem_wr_data,
    input logic [31:0] mem_rd_data,
    input logic vld_mem_addr, vld_mem_wr_addr,
    input logic dev_ack,
    input logic [1:0] dev_rsp,
    output logic [38:0] time_ticks,
    output logic link_fault
);
    if (NODES < 2 || NODES > 63 || ID < 0 || ID >= NODES) begin : g_bad_config
        initial $fatal(1, "Require 2 <= NODES <= 63 and 0 <= ID < NODES");
    end

    localparam logic [5:0] SELF = 6'(ID), LIMIT = 6'(NODES), ALL = 6'd63;
    localparam logic [2:0] IDLE = 0, TOKEN = 1, REQ = 2, RSP = 3, DATA = 4, SYNC = 5;
    localparam logic [2:0] READ = 0, WRITE = 1, BCAST = 2, SET_TIME = 3;
    localparam logic [1:0] OK = 0, FORMAT = 1, ADDRESS = 2, DEVICE = 3;
    localparam logic [48:0] PERMIT = {1'b1, TOKEN, 45'b0};

    typedef struct packed {
        logic [2:0]  kind;
        logic [5:0]  src, dst;
        logic [2:0]  op, len;
        logic [24:0] addr;
        logic [1:0]  status;
    } header_t;

    function automatic logic [48:0] encode(input logic [47:0] bits);
        return {^bits, bits};
    endfunction

    function automatic logic bad_range(input logic [24:0] addr, input logic [2:0] len,
                                       input logic [2:0] op);
        logic [11:0] remaining;
        remaining = ~addr[11:0];
        return ({9'd0, len} > remaining) || (addr[24:12] == 0 && len != 0)
                            || (op == BCAST && addr[24:12] != 0);
    endfunction

    function automatic logic has_data(input logic [2:0] kind, op, input logic [1:0] status);
        return (kind == REQ && op != READ) ||
               (kind == RSP && op == READ && status == OK);
    endfunction

    function automatic logic valid_header(input header_t h);
        if (h.src >= LIMIT || bad_range(h.addr, h.len, h.op)) return 1'b0;
        if (h.op == BCAST)
            return h.kind == REQ && h.dst == ALL && (h.status == OK || h.status == ADDRESS);
        return h.op <= WRITE && h.dst < LIMIT && h.dst != h.src &&
               (h.kind == RSP || (h.kind == REQ && h.status == OK));
    endfunction

    // One permit serializes packets. The completed host result outlives that permit.
    typedef enum logic [3:0] {
        LISTEN, FORWARD_BODY, RECEIVE_WRITE, CHECK, ACCESS, REPLY, SEND_BODY,
        WAIT_RETURN, RECEIVE_RESULT, STOPPED
    } state_t;
    state_t state;
    header_t incoming, command, packet, reply;
    logic [7:0][31:0] words;
    logic [2:0] index;
    logic last, bad_frame;
    logic [1:0] cmd_error;

    assign incoming = ring_in[47:0];
    assign command = {REQ, SELF, cmd_dst, cmd_op, cmd_len, cmd_addr, OK};
    assign reply = packet.op == BCAST ? packet :
                   {RSP, SELF, packet.src, packet.op, packet.len, packet.addr, packet.status};
    // len is the last legal index. Neither the index nor a count needs to wrap at eight.
    assign last = index == packet.len;
    assign link_fault = state == STOPPED;
    assign cmd_ready = rst_n && state == LISTEN && ring_in == PERMIT && !rsp_valid;

    always_comb begin
        cmd_error = OK;
        if (cmd_op > SET_TIME ||
            (cmd_op <= WRITE && (cmd_dst >= LIMIT || cmd_dst == SELF)) ||
            (cmd_op >= BCAST && cmd_dst != ALL) ||
            (cmd_op == SET_TIME && cmd_len != 0))
            cmd_error = FORMAT;
        else if (cmd_op != SET_TIME && bad_range(cmd_addr, cmd_len, cmd_op))
            cmd_error = ADDRESS;
    end

    // Only the owner of the permit can launch a header. When waiting for a
    // return we can therefore check the full identity without a sequence tag.
    always_comb begin
        case (state)
            LISTEN: case (incoming.kind)
                IDLE, TOKEN: bad_frame = ring_in[44:0] != 0;
                REQ, RSP: bad_frame = !valid_header(incoming) || incoming.src == SELF ||
                                      (incoming.kind == RSP && incoming.dst == SELF);
                SYNC: bad_frame = incoming.src >= LIMIT || incoming.src == SELF;
                default: bad_frame = 1'b1;
            endcase
            WAIT_RETURN: begin
                if (ring_in == 0)
                    bad_frame = 1'b0;
                else if (packet.op == SET_TIME)
                    bad_frame = incoming.kind != SYNC || incoming.src != SELF;
                else begin
                    bad_frame = !valid_header(incoming) || incoming.op != packet.op ||
                                incoming.len != packet.len || incoming.addr != packet.addr;
                    if (packet.op == BCAST)
                        bad_frame |= incoming.src != SELF;
                    else
                        bad_frame |= incoming.kind != RSP || incoming.src != packet.dst ||
                                     incoming.dst != SELF;
                end
            end
            FORWARD_BODY, RECEIVE_WRITE, RECEIVE_RESULT: begin
                bad_frame = ring_in[47:32] != {DATA, index, 10'b0};
                if (state == RECEIVE_RESULT && packet.op == BCAST)
                    bad_frame |= ring_in[31:0] != words[0];
            end
            default: bad_frame = ring_in != 0;
        endcase
        bad_frame |= ^ring_in;
    end

    logic is_reg, is_read, addr_valid, issue;
    assign is_reg = packet.addr[24:12] == 0;
    assign is_read = packet.op == READ;
    assign mem_sel = packet.addr[24:12];
    // Header validation excluded carry out of the page.
    assign mem_addr = packet.addr[11:0] + {9'b0, index};
    assign bmi_addr_node = mem_addr;
    assign mem_wr_data = words[index];
    assign bmi_wr_data_node = mem_wr_data;
    assign addr_valid = is_reg ? (is_read ? vld_reg_addr : vld_reg_wr_addr)
                               : (is_read ? vld_mem_addr : vld_mem_wr_addr);
    assign issue = rst_n && state == ACCESS && !bad_frame;
    assign bmi_rd_node = issue && is_reg && is_read;
    assign bmi_wr_node = issue && is_reg && !is_read;
    assign bmi_rd = issue && !is_reg && is_read;
    assign bmi_wr = issue && !is_reg && !is_read;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= LISTEN;
            ring_out <= ID == 0 ? PERMIT : '0;
            time_ticks <= '0;
            rsp_valid <= 1'b0;
            rsp_status <= OK;
            rsp_rdata <= '0;
            index <= '0;
            packet <= '0;
            // words are written on admission, reception or read before any valid use.
        end else begin
            ring_out <= '0;
            time_ticks <= time_ticks + 39'd1;
            if (rsp_valid && rsp_ready) rsp_valid <= 1'b0;

            if (bad_frame) state <= STOPPED;
            else case (state)
                LISTEN: begin
                    index <= '0;
                    case (incoming.kind)
                        TOKEN: begin
                            if (cmd_valid && cmd_ready) begin
                                packet <= command;
                                rsp_rdata <= '0;
                                rsp_status <= cmd_error;
                                if (cmd_error != OK) begin
                                    rsp_valid <= 1'b1;
                                    ring_out <= PERMIT;
                                end else if (cmd_op == SET_TIME) begin
                                    time_ticks <= cmd_wdata[38:0];
                                    ring_out <= encode({SYNC, SELF, cmd_wdata[38:0] + 39'd1});
                                    state <= WAIT_RETURN;
                                end else begin
                                    words <= cmd_wdata;
                                    ring_out <= encode(command);
                                    state <= cmd_op != READ ? SEND_BODY : WAIT_RETURN;
                                end
                            end else ring_out <= PERMIT;
                        end
                        SYNC: begin
                            time_ticks <= ring_in[38:0];
                            ring_out <= encode({SYNC, incoming.src, ring_in[38:0] + 39'd1});
                        end
                        REQ, RSP: begin
                            packet <= incoming;
                            if (incoming.dst == SELF || incoming.dst == ALL)
                                state <= incoming.op == READ ? CHECK : RECEIVE_WRITE;
                            else begin
                                ring_out <= ring_in;
                                if (has_data(incoming.kind, incoming.op, incoming.status)) state <= FORWARD_BODY;
                            end
                        end
                        default: ring_out <= '0;
                    endcase
                end

                FORWARD_BODY: begin
                    ring_out <= ring_in;
                    if (last) state <= LISTEN;
                    else index <= index + 3'd1;
                end

                RECEIVE_WRITE: begin
                    words[index] <= ring_in[31:0];
                    if (last) begin
                        index <= '0;
                        state <= CHECK;
                    end else index <= index + 3'd1;
                end

                CHECK: begin
                    if (!addr_valid) begin
                        packet.status <= ADDRESS;
                        state <= REPLY;
                    end else if (last) begin
                        index <= '0;
                        state <= ACCESS;
                    end else index <= index + 3'd1;
                end

                ACCESS: if (is_reg || dev_ack) begin
                    if (!is_reg && dev_rsp != 0) begin
                        packet.status <= DEVICE;
                        state <= REPLY;
                    end else begin
                        if (is_read) words[index] <= is_reg ? bmi_rd_data_node : mem_rd_data;
                        if (last) state <= REPLY;
                        else index <= index + 3'd1;
                    end
                end

                REPLY: begin
                    ring_out <= encode(reply);
                    index <= '0;
                    state <= has_data(reply.kind, reply.op, reply.status) ? SEND_BODY : LISTEN;
                end

                SEND_BODY: begin
                    ring_out <= encode({DATA, index, 10'b0, words[index]});
                    if (last) state <= packet.src == SELF ? WAIT_RETURN : LISTEN;
                    else index <= index + 3'd1;
                end

                WAIT_RETURN: if (ring_in != 0) begin
                    if (packet.op != SET_TIME) rsp_status <= incoming.status;
                    if (packet.op == BCAST || (is_read && incoming.status == OK)) begin
                        index <= '0;
                        state <= RECEIVE_RESULT;
                    end else begin
                        rsp_valid <= 1'b1;
                        ring_out <= PERMIT;
                        state <= LISTEN;
                    end
                end

                RECEIVE_RESULT: begin
                    if (is_read) rsp_rdata[{index, 5'b0} +: 32] <= ring_in[31:0];
                    if (last) begin
                        rsp_valid <= 1'b1;
                        ring_out <= PERMIT;
                        state <= LISTEN;
                    end else index <= index + 3'd1;
                end

                default: state <= STOPPED;
            endcase
        end
    end
endmodule
