`timescale 1ns/1ps
module axi_ring_channel #(
    parameter int NODES = 5,
    parameter bit OUT = 0,
    parameter logic [63:0][27:0] CAP_BYTES = '0
) (
    input  logic clk, rst_n,
    input  logic [48:0] ring_in,
    output logic [48:0] ring_out,
    output logic link_fault, irq,

    output logic [63:0] burst_addr,
    output logic [2:0] burst_len,
    output logic read_req,
    input  logic read_beat,
    input  logic [2:0] beat_index,
    input  logic [31:0] read_data,
    input  logic read_last, read_error,
    output logic store_req,
    output logic [255:0] block_data,
    input  logic store_done, store_error
);
    typedef enum logic [2:0] {
        IDLE, CHECK_LIST, FETCH, PLAN, LOAD, COMMAND, RESULT, STORE
    } state_t;
    state_t state, next_state;

    localparam logic [13:0]
        CTRL = 'h00, STATUS = 'h04, DDR_LO = 'h08, DDR_HI = 'h0c,
        NODE = 'h10, RING_WORD = 'h14, LENGTH = 'h18, PROGRESS = 'h1c,
        ERR_CODE = 'h20, IRQ_EN = 'h24, IRQ_STATUS = 'h28,
        DESC_LO = 'h2c, DESC_HI = 'h30, DESC_COUNT = 'h34, DESC_INDEX = 'h38,
        ERR_DDR_LO = 'h3c, ERR_DDR_HI = 'h40, ERR_RING = 'h44;
    localparam logic [2:0]
        OK = 0, INVALID = 1, FETCH_ERROR = 2, PAYLOAD_ERROR = 3;

    logic [11:0] csr_word;
    logic [13:0] csr;
    logic [31:0] csr_rdata, csr_wdata;
    logic csr_write, readable, writable;
    logic busy, start, done, irq_enable, pending;
    logic [63:0] cfg_ddr, desc_base;
    logic [5:0] cfg_node;
    logic [24:0] cfg_word;
    logic [31:0] cfg_length, desc_count, progress;
    logic [15:0] desc_index;
    logic [2:0] error_code, fault;
    logic [63:0] desc_addr, ddr;
    logic [24:0] ring_word;

    assign csr = {csr_word, 2'b00};
    assign busy = state != IDLE;
    assign start = csr_write && (csr == CTRL && csr_wdata[0]);
    assign irq = irq_enable && pending;

    // node_biu checks permission before issuing the single register strobe.
    // Its target queue serializes all local CSR writers, including peers.
    assign readable = csr <= ERR_RING;
    always_comb begin
        case (csr)
            CTRL, DDR_LO, DDR_HI, NODE, RING_WORD, LENGTH,
            DESC_LO, DESC_HI, DESC_COUNT: writable = !busy;
            IRQ_EN, IRQ_STATUS: writable = 1'b1;
            default: writable = 1'b0;
        endcase
    end

    always_comb begin
        case (csr)
            STATUS:     csr_rdata = {29'b0, error_code != OK, done, busy};
            DDR_LO:     csr_rdata = cfg_ddr[31:0];
            DDR_HI:     csr_rdata = cfg_ddr[63:32];
            NODE:       csr_rdata = {26'b0, cfg_node};
            RING_WORD:  csr_rdata = {7'b0, cfg_word};
            LENGTH:     csr_rdata = cfg_length;
            PROGRESS:   csr_rdata = progress;
            ERR_CODE:   csr_rdata = {29'b0, error_code};
            IRQ_EN:     csr_rdata = {31'b0, irq_enable};
            IRQ_STATUS: csr_rdata = {31'b0, pending};
            DESC_LO:    csr_rdata = desc_base[31:0];
            DESC_HI:    csr_rdata = desc_base[63:32];
            DESC_COUNT: csr_rdata = desc_count;
            DESC_INDEX: csr_rdata = {16'b0, desc_index};
            ERR_DDR_LO: csr_rdata = error_code == OK ? '0 : ddr[31:0];
            ERR_DDR_HI: csr_rdata = error_code == OK ? '0 : ddr[63:32];
            ERR_RING:   csr_rdata = error_code == OK ? '0 : {7'b0, ring_word};
            default:    csr_rdata = '0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cfg_ddr <= '0;
            cfg_node <= '0;
            cfg_word <= '0;
            cfg_length <= '0;
            desc_base <= '0;
            desc_count <= '0;
            irq_enable <= 1'b0;
        end else if (csr_write) begin
            case (csr)
                DDR_LO:     cfg_ddr[31:0] <= csr_wdata;
                DDR_HI:     cfg_ddr[63:32] <= csr_wdata;
                NODE:       cfg_node <= csr_wdata[5:0];
                RING_WORD:  cfg_word <= csr_wdata[24:0];
                LENGTH:     cfg_length <= csr_wdata;
                DESC_LO:    desc_base[31:0] <= csr_wdata;
                DESC_HI:    desc_base[63:32] <= csr_wdata;
                DESC_COUNT: desc_count <= csr_wdata;
                IRQ_EN:     irq_enable <= csr_wdata[0];
                default: ;
            endcase
        end
    end

    logic list_mode, reserved;
    logic [5:0] target;
    logic [31:0] remaining;
    logic [36:0] list_low;
    logic [32:0] ddr_low;
    logic [30:0] ring_end;
    logic [27:0] target_bytes;
    logic bad_list, bad_task;
    logic [3:0] block_words, planned_words;
    logic [31:0] block_bytes;
    logic [3:0] ddr_limit, ring_limit, by_length, by_page;
    logic [2:0] cmd_len;
    logic cmd_ready, rsp_valid;
    logic [1:0] rsp_status;
    logic [255:0] rsp_rdata;
    logic block_ok, last_block, more_entries, finish;

    logic [16:0] desc_low;
    assign desc_low = {1'b0, desc_base[19:4]} + {1'b0, desc_index};
    assign desc_addr = {desc_low[16] ? desc_base[63:20] + 44'd1 : desc_base[63:20],
                        desc_low[15:0], desc_base[3:0]};
    // An exclusive DDR end at 2^64 is legal for both list and payload.
    assign list_low = {1'b0, desc_base[35:0]} + {1'b0, desc_count, 4'd0};
    assign bad_list = desc_base[3:0] != 0 || desc_count == 0 ||
                      desc_count > 32'd65535 ||
                      (&desc_base[63:36] && list_low[36] && |list_low[35:0]);

    assign ddr_low = {1'b0, ddr[31:0]} + {1'b0, remaining};
    assign ring_end = {6'd0, ring_word} + {1'b0, remaining[31:2]};
    // An unlisted ID retains the protocol limit and runtime ring error.
    // Compare the exclusive end in words before narrowing any address.
    assign target_bytes = CAP_BYTES[target];
    assign bad_task = reserved || target < 6'd3 || target >= 6'(NODES) ||
                      ddr[1:0] != 0 || remaining == 0 || remaining[1:0] != 0 ||
                      (ring_word[24:12] == 0 && remaining != 32'd4) ||
                      ring_end > (target_bytes == 0 ? {6'd1, 25'b0} : {5'd0, target_bytes[27:2]}) ||
                      (&ddr[63:32] && ddr_low[32] && |ddr_low[31:0]);

    // Both transports use the same block. The two page sizes differ.
    assign by_length = |remaining[31:5] ? 4'd8 : {1'b0, remaining[4:2]};
    assign ddr_limit = &ddr[11:5] ? 4'd8 - {1'b0, ddr[4:2]} : 4'd8;
    assign ring_limit = &ring_word[11:3] ? 4'd8 - {1'b0, ring_word[2:0]} : 4'd8;
    assign by_page = ddr_limit < ring_limit ? ddr_limit : ring_limit;
    assign planned_words = by_length < by_page ? by_length : by_page;
    assign cmd_len = 3'(block_words - 4'd1);
    assign block_bytes = {26'b0, block_words, 2'b0};
    logic [4:0] offset;
    logic [63:0] following;
    assign offset = {1'b0, ddr[5:2]} + {1'b0, block_words};
    assign following = {offset[4] ? ddr[63:6] + 58'd1 : ddr[63:6], offset[3:0], ddr[1:0]};
    assign last_block = remaining == block_bytes;
    assign more_entries = list_mode && desc_index + 16'd1 < desc_count[15:0];

    assign read_req = state == FETCH || (!OUT && state == LOAD);
    assign store_req = OUT && state == STORE;
    assign burst_addr = state == FETCH ? desc_addr : ddr;
    assign burst_len = state == FETCH ? 3'd3 : cmd_len;

    // FETCH and LOAD always consume through RLAST, including failed reads.
    // Only the destination response can retire a block.
    always_comb begin
        next_state = state;
        fault = OK;
        block_ok = 1'b0;
        case (state)
            IDLE: ;
            CHECK_LIST: begin
                next_state = FETCH;
                if (bad_list) fault = INVALID;
            end
            FETCH: if (read_beat && read_last) begin
                if (read_error) fault = FETCH_ERROR;
                else next_state = PLAN;
            end
            PLAN: begin
                next_state = OUT ? COMMAND : LOAD;
                if (bad_task) fault = INVALID;
            end
            LOAD: if (!OUT && read_beat && read_last) begin
                if (read_error) fault = PAYLOAD_ERROR;
                else next_state = COMMAND;
            end
            COMMAND: if (cmd_ready) next_state = RESULT;
            RESULT: if (rsp_valid) begin
                if (rsp_status != 0) fault = {1'b1, rsp_status};
                else if (OUT) next_state = STORE;
                else block_ok = 1'b1;
            end
            STORE: if (OUT && store_done) begin
                if (store_error) fault = PAYLOAD_ERROR;
                else block_ok = 1'b1;
            end
            default: next_state = IDLE;
        endcase
        if (block_ok) begin
            if (!last_block) next_state = PLAN;
            else next_state = more_entries ? FETCH : IDLE;
        end
        if (fault != OK) next_state = IDLE;

        finish = busy && next_state == IDLE;
        if (state == IDLE && start)
            next_state = csr_wdata[1] ? CHECK_LIST : PLAN;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            list_mode <= 1'b0;
            desc_index <= '0;
            ddr <= '0;
            reserved <= 1'b0;
            target <= '0;
            ring_word <= '0;
            remaining <= '0;
            progress <= '0;
            block_words <= '0;
        end else begin
            state <= next_state;
            if (state == PLAN) block_words <= planned_words;
            if (start) begin
                list_mode <= csr_wdata[1];
                desc_index <= '0;
                progress <= '0;
                ddr <= cfg_ddr;
                reserved <= 1'b0;
                target <= cfg_node;
                ring_word <= cfg_word;
                remaining <= cfg_length;
            end else if (fault != OK && (state == CHECK_LIST || state == FETCH)) begin
                // A descriptor error refers to the entry, not its partial contents.
                ddr <= desc_addr;
                ring_word <= '0;
            end else if (state == FETCH && read_beat && !read_error) begin
                case (beat_index)
                    3'd0: ddr[31:0] <= read_data;
                    3'd1: ddr[63:32] <= read_data;
                    3'd2: {reserved, target, ring_word} <= read_data;
                    3'd3: remaining <= read_data;
                    default: ;
                endcase
            end else if (block_ok) begin
                if (last_block && more_entries) begin
                    desc_index <= desc_index + 16'd1;
                    progress <= '0;
                end else progress <= progress + block_bytes;
                if (!last_block) begin
                    ddr <= following;
                    ring_word <= ring_word + {21'b0, block_words};
                    remaining <= remaining - block_bytes;
                end
            end
        end
    end

    // A buffer is filled by exactly one source, then frozen through the
    // corresponding destination transaction. No partial fill is issued.
    always_ff @(posedge clk) begin
        if (!rst_n) block_data <= '0;
        else if (OUT) begin
            if (state == RESULT && rsp_valid && rsp_status == 0) block_data <= rsp_rdata;
        end else if (state == LOAD && read_beat && !read_error)
            block_data[{beat_index, 5'b0} +: 32] <= read_data;
    end

    always_ff @(posedge clk) begin
        if (!rst_n || start) begin
            done <= 1'b0;
            pending <= 1'b0;
            error_code <= OK;
        end else if (finish) begin
            done <= fault == OK;
            pending <= 1'b1;
            error_code <= fault;
        end else if (csr_write && csr == IRQ_STATUS && csr_wdata[0]) pending <= 1'b0;
    end

    node_biu #(
        .NODES(NODES), .ID(OUT ? 2 : 1),
        .SRC_UNICAST_ONLY(1'b1), .CSR_ONLY_TARGET(1'b1)
    ) dma_node (
        .clk, .rst_n, .ring_in, .ring_out, .link_fault,
        .cmd_valid(state == COMMAND), .cmd_ready,
        .cmd_op(OUT ? 3'd0 : 3'd1), .cmd_dst(target), .cmd_addr(ring_word),
        .cmd_len, .cmd_wdata(OUT ? 256'b0 : block_data),
        .rsp_valid, .rsp_ready(state == RESULT), .rsp_status, .rsp_rdata,
        .bmi_rd_node(), .bmi_wr_node(csr_write), .bmi_addr_node(csr_word),
        .bmi_wr_data_node(csr_wdata), .bmi_rd_data_node(csr_rdata),
        .vld_reg_addr(readable), .vld_reg_wr_addr(writable),
        .bmi_rd(), .bmi_wr(), .mem_addr(), .mem_sel(), .mem_wr_data(),
        .mem_rd_data(32'b0), .vld_mem_addr(1'b0), .vld_mem_wr_addr(1'b0),
        .dev_ack(1'b0), .dev_rsp(2'b0), .time_ticks()
    );

`ifdef RING_ASSERT
    logic [10:0] ddr_room;
    logic [12:0] ring_room;
    assign ddr_room = 11'd1024 - {1'b0, ddr[11:2]};
    assign ring_room = 13'd4096 - {1'b0, ring_word[11:0]};

    always_ff @(posedge clk) if (rst_n) begin
        if (start) assert (!busy);
        if (read_beat) assert (read_req);
        if (state == CHECK_LIST)
            list_known: assert (!$isunknown({desc_base, desc_count}))
                else $fatal(1, "%m unknown descriptor base or count");
        if (state == PLAN)
            task_known: assert (!$isunknown({ddr, remaining, target, ring_word, reserved}))
                else $fatal(1, "%m unknown DMA task");
        if (read_req || store_req)
            burst_known: assert (!$isunknown({burst_addr, burst_len}))
                else $fatal(1, "%m unknown burst address or length");
        if (block_ok && !last_block)
            next_ddr_known: assert (!$isunknown(following))
                else $fatal(1, "%m unknown next DDR address");
        if (state == COMMAND || state == STORE || state == LOAD) begin
            assert (block_words >= 1 && block_words <= 8);
            assert (block_bytes <= remaining);
            assert ({7'b0, block_words} <= ddr_room);
            assert ({9'b0, block_words} <= ring_room);
        end
    end
`endif
endmodule
