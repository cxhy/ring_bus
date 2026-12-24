`timescale 1ns/1ps
module node_biu #(
    parameter int NODES = 3,
    parameter int ID = 0,
    parameter int DEV_TIMEOUT_CYCLES = 0,
    // Local commands and local targets are independent of transit traffic.
    parameter bit SRC_UNICAST_ONLY = 1'b0,
    parameter bit CSR_ONLY_TARGET = 1'b0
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

    if (DEV_TIMEOUT_CYCLES < 0) begin : g_bad_timeout
        initial $fatal(1, "Require DEV_TIMEOUT_CYCLES >= 0");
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

    typedef struct packed {
        logic [5:0]  peer;
        logic        wr;
        logic [2:0]  len;
        logic [24:0] addr;
    } request_t;

    function automatic logic [5:0] successor(input logic [5:0] node);
        return node == LIMIT - 6'd1 ? 6'd0 : node + 6'd1;
    endfunction

    typedef enum logic [2:0] {AVAILABLE, WAIT_RSP, NEXT_LEG, WAIT_SYNC, COMPLETE} source_t;
    typedef enum logic [2:0] {HEADER, TRANSIT, WRITE_IN, READ_IN, RETURN_IN} rx_t;
    typedef enum logic [1:0] {RELAY, WRITE_OUT, READ_OUT, RELEASE_TOKEN} tx_t;
    typedef enum logic [1:0] {CHECK, ACCESS, REPLY} executor_t;
    source_t source;
    rx_t rx;
    tx_t tx;
    executor_t executor;

    // Each remote source can occupy at most one slot, including the head
    // under execution. The tail becomes visible only on a complete request.
    localparam int DEPTH = NODES-1;
    localparam int TARGET_WORDS = CSR_ONLY_TARGET ? 1 : 8;
    localparam int PTR_W = DEPTH <= 1 ? 1 : $clog2(DEPTH);
    localparam int NODE_W = $clog2(NODES);
    typedef logic [PTR_W-1:0] ptr_t;
    function automatic ptr_t advance(input ptr_t p);
        return p == ptr_t'(DEPTH-1) ? '0 : p + 1'b1;
    endfunction

    function automatic logic [31:0] target_index(input logic [2:0] index);
        return CSR_ONLY_TARGET ? 32'd0 : 32'(index);
    endfunction

    ptr_t head, tail;
    request_t requests [DEPTH];
    logic [31:0] payload [DEPTH][TARGET_WORDS];
    logic [NODES-1:0] queued;
    request_t front, outstanding, launch, received;
    logic [7:0][31:0] write_words;
    logic [TARGET_WORDS-1:0][31:0] read_words;
    logic [2:0] rx_index, rx_len, tx_index, exec_index;
    logic [1:0] cmd_error, reply_status;
    logic broadcast, prefer_reply;
    logic cmd_bcast, cmd_sync, next_leg, wait_sync;
    logic bad_frame, running, token_here, accept, send_leg, send_reply;
    logic is_request, is_response, with_data, enqueue, dequeue, reply_data;
    logic is_return, return_done;
    logic [5:0] return_age;
    header_t incoming;

    assign incoming = ring_in[47:0];
    assign is_return = rx == HEADER && incoming.kind == REQ && incoming.src == SELF;
    assign received = {is_return ? incoming.dst : incoming.src,
                       incoming.op == WRITE, incoming.len, incoming.addr};
    assign with_data = has_data(incoming.kind, incoming.op, incoming.status);
    assign is_request = rx == HEADER && incoming.kind == REQ && incoming.dst == SELF;
    assign is_response = rx == HEADER && incoming.kind == RSP && incoming.dst == SELF;
    assign return_done = (is_return && !with_data) || (rx == RETURN_IN && rx_index == rx_len);
    assign front = (|queued) ? requests[head] : '0;

    assign cmd_bcast = !SRC_UNICAST_ONLY && cmd_op == BCAST;
    assign cmd_sync = !SRC_UNICAST_ONLY && cmd_op == SET_TIME;
    assign next_leg = !SRC_UNICAST_ONLY && source == NEXT_LEG;
    assign wait_sync = !SRC_UNICAST_ONLY && source == WAIT_SYNC;

    always_comb begin
        cmd_error = OK;
        if (cmd_op > (SRC_UNICAST_ONLY ? WRITE : SET_TIME) ||
            (cmd_op <= WRITE && (cmd_dst >= LIMIT || cmd_dst == SELF)) ||
            (cmd_op >= BCAST && cmd_dst != ALL) ||
            (cmd_sync && cmd_len != 0))
            cmd_error = FORMAT;
        else if (!cmd_sync && bad_range(cmd_addr, cmd_len, cmd_op))
            cmd_error = ADDRESS;
    end

    logic bad_header, duplicate_request, unexpected_reply, unexpected_return;
    // An unclaimed REQ must be the first non-idle flit after launch.
    // A ring with a missing ID has between 2 and NODES-1 registered hops.
    assign unexpected_return = is_return && (source != WAIT_RSP || received != outstanding ||
                                             return_age < 6'd2 || incoming.dst == 0);
    assign bad_header = |{incoming.src >= LIMIT, incoming.src == SELF && !is_return,
                          incoming.dst >= LIMIT, incoming.dst == incoming.src,
                          incoming.op > WRITE, bad_range(incoming.addr, incoming.len, incoming.op),
                          incoming.kind == REQ && incoming.status != OK,
                          incoming.status == FORMAT,
                          incoming.status == DEVICE && incoming.addr[24:12] == 0};
    assign duplicate_request = is_request && incoming.src < LIMIT && queued[NODE_W'(incoming.src)];
    assign unexpected_reply = is_response && (source != WAIT_RSP || received != outstanding);

    // Transit packets and locally consumed packets share one framing check.
    // An unclaimed write can wrap before we finish sending its DATA or TOKEN.
    always_comb begin
        if (wait_sync)
            bad_frame = ring_in != 0 && (incoming.kind != SYNC || incoming.src != SELF);
        else if (rx != HEADER)
            bad_frame = ring_in[47:32] != {DATA, rx_index, 10'b0} ||
                        (rx == RETURN_IN && ring_in[31:0] != write_words[rx_index]);
        else if (tx != RELAY && !is_return) bad_frame = ring_in != 0;
        else case (incoming.kind)
            IDLE, TOKEN: bad_frame = ring_in[44:0] != 0;
            SYNC: bad_frame = incoming.src >= LIMIT || incoming.src == SELF;
            REQ, RSP: bad_frame = bad_header || duplicate_request || unexpected_reply || unexpected_return;
            default: bad_frame = 1'b1;
        endcase
        bad_frame |= ^ring_in;
    end

    assign running = rst_n && !link_fault && !bad_frame;
    always_ff @(posedge clk) begin
        if (!rst_n) link_fault <= 1'b0;
        else if (bad_frame) link_fault <= 1'b1;
    end

    // A stalled client blocks only its own command slot. A pending reply
    // competes with either a new command or the next broadcast leg.
    assign token_here = rst_n && !link_fault && tx == RELAY && rx == HEADER &&
                        !wait_sync && ring_in == PERMIT;
    assign cmd_ready = token_here && source == AVAILABLE && !(prefer_reply && executor == REPLY);
    assign accept = cmd_ready && cmd_valid;
    assign send_leg = token_here && next_leg && !(prefer_reply && executor == REPLY);
    assign send_reply = token_here && executor == REPLY && !accept && !send_leg;
    assign launch = next_leg ? outstanding :
                    {cmd_bcast ? successor(SELF) : cmd_dst, cmd_op != READ, cmd_len, cmd_addr};
    assign rsp_valid = source == COMPLETE;

    // Closing the return window never retires a request.
    always_ff @(posedge clk) begin
        if (!rst_n) return_age <= '0;
        else if (running) begin
            if (send_leg || (accept && cmd_error == OK && !cmd_sync))
                return_age <= 6'd1;
            else if (ring_in == 0 && return_age != 0 && return_age < LIMIT - 6'd1)
                return_age <= return_age + 6'd1;
            else return_age <= '0;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            source <= AVAILABLE;
            rsp_rdata <= '0;
            rsp_status <= OK;
            broadcast <= 1'b0;
            outstanding <= '0;
        end else if (rsp_valid && rsp_ready) begin
            source <= AVAILABLE;
        end else if (running) case (source)
            AVAILABLE: if (accept) begin
                rsp_rdata <= '0;
                rsp_status <= cmd_error;
                broadcast <= cmd_bcast;
                if (cmd_error != OK) source <= COMPLETE;
                else if (cmd_sync) source <= WAIT_SYNC;
                else begin
                    outstanding <= launch;
                    if (launch.wr) write_words <= cmd_wdata;
                    source <= WAIT_RSP;
                end
            end
            WAIT_SYNC: if (incoming.kind == SYNC) source <= COMPLETE;
            WAIT_RSP: if (is_response || return_done) begin
                if (return_done) rsp_status <= ADDRESS;
                else if (incoming.status != OK) rsp_status <= incoming.status;
                if (!SRC_UNICAST_ONLY && broadcast && successor(outstanding.peer) != SELF) begin
                    outstanding.peer <= successor(outstanding.peer);
                    source <= NEXT_LEG;
                end else if (return_done || !with_data) source <= COMPLETE;
            end else if (rx == READ_IN) begin
                rsp_rdata[{rx_index, 5'b0} +: 32] <= ring_in[31:0];
                if (rx_index == rx_len) source <= COMPLETE;
            end
            NEXT_LEG: if (send_leg) source <= WAIT_RSP;
            COMPLETE: source <= COMPLETE;
            default: source <= AVAILABLE;
        endcase
    end

    assign enqueue = (is_request && !with_data) || (rx == WRITE_IN && rx_index == rx_len);
    assign reply_data = !front.wr && reply_status == OK;
    assign dequeue = (send_reply && !reply_data) || (tx == READ_OUT && tx_index == front.len);

    // Enqueue needs an inbound request. Dequeue needs TOKEN or an outbound
    // DATA cycle with idle input, so the two events are mutually exclusive.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rx <= HEADER;
            rx_index <= '0;
            rx_len <= '0;
            head <= '0;
            tail <= '0;
            queued <= '0;
        end else if (running) begin
            if (rx == HEADER) begin
                if (is_request) requests[tail] <= received;
                if (with_data) begin
                    rx_len <= incoming.len;
                    rx_index <= '0;
                    if (is_request) rx <= WRITE_IN;
                    else if (is_response) rx <= READ_IN;
                    else if (is_return) rx <= RETURN_IN;
                    else rx <= TRANSIT;
                end
            end else begin
                // Drain every DATA flit even for a Memory write that will be denied.
                if (rx == WRITE_IN && (!CSR_ONLY_TARGET || rx_index == 3'd0))
                    payload[tail][target_index(rx_index)] <= ring_in[31:0];
                if (rx_index == rx_len) rx <= HEADER;
                else rx_index <= rx_index + 3'd1;
            end
            if (enqueue) begin
                queued[NODE_W'(is_request ? incoming.src : requests[tail].peer)] <= 1'b1;
                tail <= advance(tail);
            end else if (dequeue) begin
                queued[NODE_W'(front.peer)] <= 1'b0;
                head <= advance(head);
            end
        end
    end

    localparam int WAIT_W = DEV_TIMEOUT_CYCLES <= 1 ? 1 : $clog2(DEV_TIMEOUT_CYCLES);
    localparam logic [WAIT_W-1:0] LAST_WAIT = WAIT_W'(DEV_TIMEOUT_CYCLES - 1);
    logic [WAIT_W-1:0] wait_count;
    logic mem_quarantined;
    logic is_reg, permitted, issue, last_exec_word;
    assign mem_sel = front.addr[24:12];
    assign is_reg = mem_sel == 0;
    assign mem_addr = front.addr[11:0] + {9'b0, exec_index};
    assign bmi_addr_node = mem_addr;
    assign mem_wr_data = front.wr ? payload[head][target_index(exec_index)] : '0;
    assign bmi_wr_data_node = mem_wr_data;
    assign permitted = is_reg ? (front.wr ? vld_reg_wr_addr : vld_reg_addr)
                              : !CSR_ONLY_TARGET && (front.wr ? vld_mem_wr_addr : vld_mem_addr);
    assign last_exec_word = CSR_ONLY_TARGET || exec_index == front.len;
    assign issue = running && executor == ACCESS;
    assign bmi_rd_node = issue && is_reg && !front.wr;
    assign bmi_wr_node = issue && is_reg && front.wr;
    assign bmi_rd = issue && !is_reg && !front.wr;
    assign bmi_wr = issue && !is_reg && front.wr;

    // The head remains allocated through the final response flit.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            executor <= CHECK;
            wait_count <= '0;
            mem_quarantined <= 1'b0;
            exec_index <= '0;
            reply_status <= OK;
        end else if (running) case (executor)
            CHECK: if (|queued) begin
                if (!permitted) begin
                    reply_status <= ADDRESS;
                    executor <= REPLY;
                end else if (last_exec_word) begin
                    exec_index <= '0;
                    if (!is_reg && mem_quarantined) begin
                        reply_status <= DEVICE;
                        executor <= REPLY;
                    end else executor <= ACCESS;
                end else exec_index <= exec_index + 3'd1;
            end
            ACCESS: if (is_reg || dev_ack) begin
                wait_count <= '0;
                if (!is_reg && dev_rsp != 0) begin
                    reply_status <= DEVICE;
                    executor <= REPLY;
                end else begin
                    if (!front.wr)
                        read_words[target_index(exec_index)] <= is_reg ? bmi_rd_data_node : mem_rd_data;
                    if (last_exec_word) executor <= REPLY;
                    else exec_index <= exec_index + 3'd1;
                end
            end else if (DEV_TIMEOUT_CYCLES != 0 && wait_count == LAST_WAIT) begin
                // Untagged late acks must be purged by device reset.
                wait_count <= '0;
                mem_quarantined <= 1'b1;
                reply_status <= DEVICE;
                executor <= REPLY;
            end else if (DEV_TIMEOUT_CYCLES != 0) wait_count <= wait_count + 1'b1;
            REPLY: if (dequeue) begin
                reply_status <= OK;
                exec_index <= '0;
                executor <= CHECK;
            end
            default: executor <= CHECK;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            tx <= RELAY;
            tx_index <= '0;
            ring_out <= ID == 0 ? PERMIT : '0;
            time_ticks <= '0;
            prefer_reply <= 1'b1;
        end else begin
            ring_out <= '0;
            time_ticks <= time_ticks + 39'd1;
            if (running) case (tx)
                RELAY: begin
                    tx_index <= '0;
                    if (send_reply) begin
                        prefer_reply <= 1'b0;
                        ring_out <= encode({RSP, SELF, front.peer, 2'b0, front.wr,
                                            front.len, front.addr, reply_status});
                        tx <= reply_data ? READ_OUT : RELEASE_TOKEN;
                    end else if (accept || send_leg) begin
                        prefer_reply <= 1'b1;
                        if (accept && cmd_error != OK) ring_out <= PERMIT;
                        else if (accept && cmd_sync) begin
                            time_ticks <= cmd_wdata[38:0];
                            ring_out <= encode({SYNC, SELF, cmd_wdata[38:0] + 39'd1});
                        end else begin
                            ring_out <= encode({REQ, SELF, launch.peer, 2'b0, launch.wr,
                                                launch.len, launch.addr, OK});
                            tx <= launch.wr ? WRITE_OUT : RELEASE_TOKEN;
                        end
                    end else if (rx == HEADER && incoming.kind == SYNC) begin
                        if (wait_sync) ring_out <= PERMIT;
                        else begin
                            time_ticks <= ring_in[38:0];
                            ring_out <= encode({SYNC, incoming.src, ring_in[38:0] + 39'd1});
                        end
                    end else if (rx == TRANSIT || (rx == HEADER && !is_request && !is_response && !is_return))
                        ring_out <= ring_in;
                end
                WRITE_OUT: begin
                    ring_out <= encode({DATA, tx_index, 10'b0, write_words[tx_index]});
                    if (tx_index == outstanding.len) tx <= RELEASE_TOKEN;
                    else tx_index <= tx_index + 3'd1;
                end
                READ_OUT: begin
                    ring_out <= encode({DATA, tx_index, 10'b0, read_words[target_index(tx_index)]});
                    if (tx_index == front.len) tx <= RELEASE_TOKEN;
                    else tx_index <= tx_index + 3'd1;
                end
                RELEASE_TOKEN: begin
                    ring_out <= PERMIT;
                    tx <= RELAY;
                end
            endcase
        end
    end
`ifdef RING_ASSERT
    always_ff @(posedge clk) if (running) begin
        assert (!(enqueue && dequeue));
        assert (!queued[NODE_W'(SELF)]);
        assert (int'(head) < DEPTH && int'(tail) < DEPTH);
        if (enqueue) assert ($countones(queued) < DEPTH);
        if (dequeue) assert (queued[NODE_W'(front.peer)]);
        if (executor != CHECK) assert (|queued);
        if (token_here) assert (!bad_frame);
        if (CSR_ONLY_TARGET) begin
            assert (exec_index == 0 && !bmi_rd && !bmi_wr);
            if (executor == ACCESS) assert (is_reg && front.len == 0);
            if (tx == READ_OUT) assert (tx_index == 0 && front.len == 0);
        end
        if (SRC_UNICAST_ONLY) assert (!broadcast && source != NEXT_LEG && source != WAIT_SYNC);
        if (mem_quarantined) assert (!(bmi_rd || bmi_wr));
        if (is_return || rx == RETURN_IN) assert (!enqueue && source == WAIT_RSP);
        assert ($onehot0({send_reply, send_leg, accept}));
    end
`endif
endmodule
