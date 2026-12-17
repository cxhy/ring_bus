`timescale 1ns/1ps

// --- Simulated External Definitions (To make code compilable) ---
typedef struct packed {
    logic        last;
    logic        ET;
    logic        ST;
    logic [7:0]  opcode;
    logic [5:0]  node_id;
    logic [2:0]  len;
    logic        bc;
    logic [31:0] addr;
    logic [255:0] data; // Assume max width 256
} cbc_ring_intf_s;

module node_biu #(
    parameter W_BIU_DLY_S     = 20,
    parameter W_INC_S         = 29,
    parameter MEM_MAX_WIDTH   = 32,
    parameter MAX_WIDTH       = 32,
    parameter WIDTH           = (MAX_WIDTH > 256) ? 256 : MAX_WIDTH,
    parameter ID_W            = 12,
    parameter W_NS_TOP        = 32,
    parameter MEM_UPROUND     = (MEM_MAX_WIDTH + WIDTH - 1) / WIDTH,
    parameter UPROUND         = (MAX_WIDTH + WIDTH - 1) / WIDTH,
    parameter DEPTH_RSP       = 8,
    parameter DEPTH_REQ       = 8,
    parameter LEN_BITS        = 3,
    parameter LEN_OFST        = 26
)(
    //----------------- biu -----------------//
    input  cbc_ring_intf_s           bus_in,
    output cbc_ring_intf_s           bus_out,
    //---------------- master (BMI) --------//
    input  logic                     dev_ack,
    input  logic [1:0]               dev_rsp,
    output logic                     bmi_rd,
    output logic                     bmi_wr,
    output logic [11:0]              mem_addr,
    input  logic [MEM_MAX_WIDTH-1:0] mem_rd_data,
    output logic [MEM_MAX_WIDTH-1:0] mem_wr_data,
    output logic                     bmi_bc,
    //---------------- slave (BSI) ---------//
    input  logic                     bsi_wr,
    input  logic [183:0]             bsi_wr_data,
    input  logic [1:0]               bsi_wr_full_word,
    input  logic [2:0]               bsi_fifo_index,
    output logic                     bsi_cred,
    output logic                     bsi_excpt,
    output logic [$clog2(96+1)-1:0]  bsi_dev_cred,
    output logic [$clog2(48+1)-1:0]  bsi_xbc_cred,
    //---------------- sys -----------------//
    input  logic [5:0]               node_id,
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic                     disable_to_biu,
    input  logic                     gated_clk,
    //--------------- device ---------------//
    output logic [63:0]              ts_ns,
    output logic [63:0]              ts_sns,
    //----------- internal interface -------//
    output logic                     bmi_rd_node,
    output logic                     bmi_wr_node,
    output logic [ID_W-1:0]          bmi_addr_node,
    output logic [31:0]              bmi_wr_data_node,
    input  logic [31:0]              bmi_rd_data_node,
    output logic [48+WIDTH-1:0]      o_bmi_req_out,
    //--------------------------------------//
    input  logic                     vld_reg_addr,
    input  logic                     vld_mem_addr,
    input  logic                     vld_reg_wr_addr,
    input  logic                     vld_mem_wr_addr,
    output logic [12:0]              mem_sel,
    //---------------- misc ----------------//
    input  logic [W_BIU_DLY_S-1:0]   i_biu_delay,
    input  logic [W_INC_S-1:0]       i_inc_value,
    input  logic [W_NS_TOP-1:0]      i_ns_top,
    input  logic [4:0]               right_shift,
    input  logic                     bc_en
);

    // Functional reconstruction for the simulated struct. No physical ring codec.
    // All interfaces use gated_clk. clk must be synchronous and not independently gated.
    localparam logic [2:0] RD = 0, WR = 1, RD_ECC = 2;
    localparam logic [2:0] DATA_ERR = 1, OK = 2, ADDR_ERR = 3, REQ_ERR = 4;
    localparam int PTR_W = DEPTH_REQ > 1 ? $clog2(DEPTH_REQ) : 1;
    localparam int CNT_W = PTR_W + 1;

    initial begin
        if (WIDTH != 32 || MAX_WIDTH != 32 || MEM_MAX_WIDTH != 32 || ID_W != 12 ||
            MEM_UPROUND != 1 || UPROUND != 1 || DEPTH_REQ < 1 || DEPTH_RSP != 8 ||
            LEN_BITS != 3 || LEN_OFST != 26 ||
            W_NS_TOP != 32 || W_INC_S != 29 || W_BIU_DLY_S != 20)
            $fatal(1, "Only the reference defaults with positive DEPTH_REQ are supported");
    end

    typedef struct packed {
        logic [7:0]  op;
        logic [5:0]  id;
        logic [2:0]  len;
        logic        bc;
        logic [31:0] addr;
    } header_t;
    typedef struct packed {
        header_t h;
        logic bad;
        logic [7:0][31:0] words;
    } request_t;
    typedef enum logic [1:0] {IDLE, CHECK, ACCESS, REPLY} phase_t;

    // BSI middle beats repeat len even when ST, ET, opcode and data are all zero.
    wire valid_in = bus_in.ST || bus_in.ET || |bus_in.opcode || |bus_in.len;
    wire broadcast = bus_in.node_id == 6'h3f;
    wire bypass = valid_in && (disable_to_biu || broadcast || bus_in.node_id != node_id);
    wire to_local = broadcast ? bc_en && bus_in.opcode[2:0] == WR
                              : bus_in.node_id == node_id;
    wire time_flit = bus_in.opcode == 8'h03 && (bus_in.ST ^ bus_in.ET);
    wire local_req = valid_in && !disable_to_biu && to_local &&
                     !bus_in.opcode[7] && !time_flit;

    // A VC1 burst is a contiguous series of len+1 words with a repeated header.
    // Keep the whole packet until ET. Never issue a prefix of an incomplete frame.
    header_t incoming;
    request_t assembly, packet;
    logic collecting, enqueue, framing_fault;
    logic [2:0] next_word;
    assign incoming = {bus_in.opcode, bus_in.node_id, bus_in.len, bus_in.bc, bus_in.addr};
    wire start_burst = local_req && bus_in.ST && !bus_in.ET && bus_in.len != 0 &&
                       bus_in.opcode[5] && bus_in.opcode[2:0] == WR &&
                       |bus_in.addr[24:12] && !broadcast;
    wire continuation = collecting && local_req && !bus_in.ST;
    wire last_word = next_word == assembly.h.len;

    always_comb begin
        packet = '0;
        packet.h = incoming;
        packet.words[0] = bus_in.data[31:0];
        packet.bad = bus_in.len != 0 || !bus_in.ET;
        enqueue = local_req && bus_in.ST && !start_burst;
        framing_fault = (collecting && !continuation) ||
                        (local_req && !bus_in.ST && !collecting);
        if (continuation) begin
            packet = assembly;
            packet.words[next_word] = bus_in.data[31:0];
            packet.bad = assembly.bad || incoming != assembly.h || bus_in.ET != last_word;
            enqueue = bus_in.ET || last_word;
        end
    end

    always_ff @(posedge gated_clk) begin
        if (!rst_n) begin
            collecting <= 0;
            next_word <= 0;
            assembly <= '0;
        end else if (start_burst) begin
            collecting <= 1;
            next_word <= 1;
            assembly.h <= incoming;
            assembly.words <= packet.words;
            assembly.bad <= 0;
        end else if (continuation && !enqueue) begin
            assembly <= packet;
            next_word <= next_word + 3'd1;
        end else begin
            collecting <= 0;
        end
    end

    // One producer and one consumer per queue. Pop reads the old head even
    // when a full queue accepts a replacement at that same rising edge.
    logic [$bits(packet)-1:0] head [0:1];
    logic [1:0] available, take, overflow;
    phase_t phase;
    assign take[0] = phase == IDLE && available[0];
    assign take[1] = phase == IDLE && !available[0] && available[1];

    function automatic logic [PTR_W-1:0] advance(input logic [PTR_W-1:0] ptr);
        advance = ptr == PTR_W'($unsigned(DEPTH_REQ - 1)) ? '0 : ptr + 1'b1;
    endfunction

    for (genvar vc = 0; vc < 2; vc++) begin : queues
        logic [$bits(packet)-1:0] entries [0:DEPTH_REQ-1];
        logic [PTR_W-1:0] rd, wr;
        logic [CNT_W-1:0] used;
        wire offer = enqueue && packet.h.op[5] == vc[0];
        wire push = offer && !overflow[vc];
        assign overflow[vc] = offer && used == CNT_W'($unsigned(DEPTH_REQ)) && !take[vc];
        assign available[vc] = used != 0;
        assign head[vc] = entries[rd];
        always_ff @(posedge gated_clk) begin
            if (!rst_n) begin
                rd <= 0;
                wr <= 0;
                used <= 0;
            end else begin
                if (push) begin
                    entries[wr] <= packet;
                    wr <= advance(wr);
                end
                if (take[vc]) rd <= advance(rd);
                case ({push, take[vc]})
                    2'b10: used <= used + 1'b1;
                    2'b01: used <= used - 1'b1;
                    default: ;
                endcase
            end
        end
    end

    // CHECK presents each candidate address for one cycle before sampling vld.
    // The decoder must be stable for the duration of the transaction.
    request_t active;
    logic [2:0] beat;
    logic [2:0] status;
    logic [31:0] result;
    logic send_response, send_bsi;
    wire is_mem = |active.h.addr[24:12];
    wire is_write = active.h.op[2:0] == WR;
    wire is_bc = active.h.id == 6'h3f;
    wire legal_op = is_write || active.h.op[2:0] == RD || active.h.op[2:0] == RD_ECC;
    wire [12:0] offset = {1'b0, active.h.addr[11:0]} + {10'b0, beat};
    wire [31:0] word = active.words[beat];
    wire addr_valid = is_mem ? (is_write ? vld_mem_wr_addr : vld_mem_addr)
                             : (is_write ? vld_reg_wr_addr : vld_reg_addr);

    assign bmi_addr_node = offset[11:0];
    assign mem_addr = offset[11:0];
    assign mem_sel = active.h.addr[24:12];
    assign mem_wr_data = word;
    assign bmi_wr_data_node = word;
    assign bmi_rd_node = phase == ACCESS && !is_mem && !is_write;
    assign bmi_wr_node = phase == ACCESS && !is_mem && is_write;
    assign bmi_rd = phase == ACCESS && is_mem && !is_write;
    assign bmi_wr = phase == ACCESS && is_mem && is_write;
    assign bmi_bc = phase == ACCESS && is_bc;
    assign o_bmi_req_out = {active.h.op, active.h.id, active.h.len, active.h.bc,
                            active.h.addr[29:12], offset[11:0], word};

    // The active transaction owns a response slot until granted. No request
    // can change a stalled device command or overwrite an unsent response.
    always_ff @(posedge gated_clk) begin
        if (!rst_n) begin
            phase <= IDLE;
            active <= '0;
            beat <= 0;
            status <= 0;
            result <= 0;
        end else case (phase)
            IDLE: if (|take) begin
                active <= head[take[1]];
                phase <= CHECK;
                beat <= 0;
                result <= 0;
                status <= OK;
            end
            CHECK: begin
                if (active.bad || active.h.op[6] || !legal_op) begin
                    status <= REQ_ERR;
                    phase <= is_bc ? IDLE : REPLY;
                end else if (offset[12] || !addr_valid) begin
                    status <= ADDR_ERR;
                    phase <= is_bc ? IDLE : REPLY;
                end else if (beat == active.h.len) begin
                    beat <= 0;
                    phase <= ACCESS;
                end else begin
                    beat <= beat + 3'd1;
                end
            end
            ACCESS: if (!is_mem || dev_ack) begin
                if (is_mem && dev_rsp != 0) begin
                    status <= DATA_ERR;
                    phase <= is_bc ? IDLE : REPLY;
                end else if (beat == active.h.len) begin
                    if (!is_write) result <= is_mem ? mem_rd_data : bmi_rd_data_node;
                    phase <= is_bc ? IDLE : REPLY;
                end else begin
                    beat <= beat + 3'd1;
                end
            end
            REPLY: if (send_response) phase <= IDLE;
            default: phase <= IDLE;
        endcase
    end

    // Full-packet reservation before injection. There is no identified return
    // encoding in the surviving interface. Only reset replenishes these budgets.
    logic sending;
    logic [2:0] tx_beat, payload_count, fifo_index;
    logic [5:0] tx_id;
    logic [191:0] payload;
    wire [2:0] cost = {bsi_wr_full_word, 1'b1};
    assign bsi_cred = rst_n && !disable_to_biu && !sending && bsi_dev_cred >= {4'b0, cost}
                     && bsi_xbc_cred >= {3'b0, cost};

    always_ff @(posedge gated_clk) begin
        if (!rst_n) begin
            sending <= 0;
            tx_beat <= 0;
            payload_count <= 0;
            tx_id <= 0;
            fifo_index <= 0;
            payload <= 0;
            bsi_dev_cred <= 7'd96;
            bsi_xbc_cred <= 6'd48;
            bsi_excpt <= 0;
        end else begin
            if (|overflow || framing_fault || (bsi_wr && bsi_wr_full_word == 0))
                bsi_excpt <= 1;
            if (bsi_wr && bsi_cred && bsi_wr_full_word != 0) begin
                bsi_dev_cred <= bsi_dev_cred - {4'b0, cost};
                bsi_xbc_cred <= bsi_xbc_cred - {3'b0, cost};
                sending <= 1;
                tx_beat <= 0;
                tx_id <= node_id;
                payload_count <= {bsi_wr_full_word, 1'b0};
                fifo_index <= bsi_fifo_index;
                payload <= {8'd0, bsi_wr_data[183:128], 8'd0, bsi_wr_data[119:64],
                            8'd0, bsi_wr_data[55:0]};
            end else if (send_bsi) begin
                if (tx_beat == payload_count) sending <= 0;
                else tx_beat <= tx_beat + 3'd1;
                if (tx_beat != 0) payload <= payload >> 32;
            end
        end
    end

    // Responses win at local packet boundaries. Transit always preempts.
    always_comb begin
        send_response = 0;
        send_bsi = 0;
        bus_out = '0;
        if (rst_n) begin
            if (bypass) begin
                bus_out = bus_in;
            end else if (!disable_to_biu && phase == REPLY && !(sending && tx_beat != 0)) begin
                send_response = 1;
                bus_out.ST = 1;
                bus_out.ET = 1;
                bus_out.opcode = {1'b1, active.h.op[6:5], 2'b00, status};
                bus_out.node_id = active.h.id;
                bus_out.data[31:0] = result;
            end else if (!disable_to_biu && sending) begin
                send_bsi = 1;
                bus_out.ST = tx_beat == 0;
                bus_out.ET = tx_beat == payload_count;
                bus_out.node_id = tx_id;
                bus_out.len = payload_count - 3'd1;
                if (tx_beat == 0)
                    bus_out.addr = {3'd0, bus_out.len, 22'd0, fifo_index, 1'b0};
                else
                    bus_out.data[31:0] = payload[31:0];
            end
        end
        bus_out.last = ^{bus_out.ET, bus_out.ST, bus_out.opcode, bus_out.node_id,
                         bus_out.len, bus_out.bc, bus_out.addr, bus_out.data[31:0]};
    end

    // Consecutive type-3 low/high words load a Q64.16 timestamp. The reference
    // delay shift is retained. One rollover per tick assumes both
    // the initial compensated value and the increment are below the period.
    logic [31:0] time_low;
    logic [5:0] time_id;
    logic time_pending, synced;
    logic [79:0] timestamp;
    wire [79:0] tick = timestamp + {51'd0, i_inc_value};
    wire [79:0] period = {32'd0, i_ns_top, 16'd0};
    assign ts_ns = timestamp[79:16];
    assign ts_sns = timestamp[63:0];

    always_ff @(posedge gated_clk) begin
        if (!rst_n) begin
            time_low <= 0;
            time_id <= 0;
            time_pending <= 0;
            synced <= 0;
            timestamp <= 0;
        end else begin
            time_pending <= !disable_to_biu && time_flit && bus_in.ST;
            if (!disable_to_biu && time_flit && bus_in.ST) begin
                time_low <= bus_in.data[31:0];
                time_id <= bus_in.node_id;
            end
            if (!disable_to_biu && time_pending && time_flit && bus_in.ET &&
                bus_in.node_id == time_id) begin
                timestamp <= {16'b0, bus_in.data[31:0], time_low} + {40'd0, i_biu_delay, 20'd0};
                synced <= 1;
            end else if (synced) begin
                timestamp <= period != 0 && tick >= period ? tick - period : tick;
            end
        end
    end

endmodule
