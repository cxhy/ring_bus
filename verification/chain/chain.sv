`timescale 1ns/1ps
module chain #(parameter int N = 5);
    localparam logic [2:0] TOKEN = 1, REQ = 2, RSP = 3, DATA = 4;
    localparam int PAIRS = N*(N-1);
    typedef logic [48:0] flit_t;
    typedef logic [255:0] block_t;
    localparam flit_t PERMIT = {1'b1, TOKEN, 45'b0};

    logic clk = 0, rst_n = 0, dev_ack = 0;
    flit_t link [N];
    logic [N-1:0] cmd_valid = '0;
    logic [N-1:0] cmd_ready, rsp_valid, fault;
    logic [N-1:0] reg_rd, reg_wr, mem_rd, mem_wr;
    logic [1:0] rsp_status [N];
    block_t rsp_data [N];
    logic [11:0] reg_addr [N], mem_addr [N];
    logic [12:0] mem_sel [N];
    logic [31:0] reg_wdata [N], mem_wdata [N];
    logic [31:0] device [N][8];

    int source = 0, target = 0, words = 1;
    bit write_cmd, rsp_ready, active;
    logic [24:0] address;
    block_t payload;

    always #5 clk = !clk;
    for (genvar node = 0; node < N; node++) begin : g_node
        node_biu #(.NODES(N), .ID(node)) dut (
            .clk, .rst_n, .ring_in(link[(node+N-1)%N]), .ring_out(link[node]),
            .cmd_valid(cmd_valid[node]), .cmd_ready(cmd_ready[node]),
            .cmd_op({2'b0, write_cmd}), .cmd_dst(6'(target)), .cmd_addr(address),
            .cmd_len(3'(words-1)), .cmd_wdata(payload),
            .rsp_valid(rsp_valid[node]), .rsp_ready,
            .rsp_status(rsp_status[node]), .rsp_rdata(rsp_data[node]),
            .bmi_rd_node(reg_rd[node]), .bmi_wr_node(reg_wr[node]),
            .bmi_addr_node(reg_addr[node]), .bmi_wr_data_node(reg_wdata[node]),
            .bmi_rd_data_node(device[node][reg_addr[node][2:0]]),
            .vld_reg_addr(1'b1), .vld_reg_wr_addr(1'b1),
            .bmi_rd(mem_rd[node]), .bmi_wr(mem_wr[node]), .mem_addr(mem_addr[node]),
            .mem_sel(mem_sel[node]), .mem_wr_data(mem_wdata[node]),
            .mem_rd_data(device[node][mem_addr[node][2:0]]),
            .vld_mem_addr(1'b1), .vld_mem_wr_addr(1'b1),
            .dev_ack, .dev_rsp(2'd0), .time_ticks(), .link_fault(fault[node])
        );
    end

    function automatic flit_t encode(input logic [47:0] body);
        return {^body, body};
    endfunction

    int tx_next [N] = '{default:0};
    int rx_left [N] = '{default:0};
    logic [2:0] rx_kind [N];
    int rx_dst [N];
    bit tx_reply [N];
    int sent = 0, replied, transferred, completed, stalled = 0;
    int checked_bypass = 0, checked_data_bypass = 0;
    bit request_received, response_received, device_stalled;

    task automatic step;
        flit_t before_edge [N];
        logic [N-1:0] accepted;
        logic [3:0] enables, expected_enables;
        logic [11:0] device_addr;
        logic [31:0] device_wdata;
        bit is_reg;

        @(posedge clk);
        before_edge = link;
        accepted = cmd_valid & cmd_ready;
        is_reg = address[24:12] == 0;
        for (int node = 0; node < N; node++) begin
            enables = {reg_rd[node], reg_wr[node], mem_rd[node], mem_wr[node]};
            if (node == target && device_stalled && enables == 0)
                $fatal(1, "N=%0d node=%0d withdrew a stalled Memory access", N, node);
            if (enables != 0) begin
                expected_enables = 4'b1000 >> {~is_reg, write_cmd};
                device_addr = is_reg ? reg_addr[node] : mem_addr[node];
                device_wdata = is_reg ? reg_wdata[node] : mem_wdata[node];
                if (!active || node != target || !request_received || transferred >= words ||
                    enables !== expected_enables || device_addr !== address[11:0] + 12'(transferred) ||
                    (!is_reg && mem_sel[node] !== address[24:12]) ||
                    (write_cmd && device_wdata !== payload[32*transferred +: 32]))
                    $fatal(1, "N=%0d src=%0d dst=%0d node=%0d unexpected device word %0d enables=%b addr=%h data=%h",
                           N, source, target, node, transferred, enables, device_addr, device_wdata);
                device_stalled = !is_reg && !dev_ack;
                if (!device_stalled) begin
                    if (write_cmd) device[node][device_addr[2:0]] <= device_wdata;
                    transferred++;
                end
            end
            if (node == source && stalled != 0 && !rsp_valid[node])
                $fatal(1, "N=%0d node=%0d withdrew a stalled completion", N, node);
            if (rsp_valid[node]) begin
                if (!active || node != source || !response_received || completed != 0 ||
                    rsp_status[node] !== 2'd0 || rsp_data[node] !== (write_cmd ? '0 : payload))
                    $fatal(1, "N=%0d src=%0d dst=%0d node=%0d unexpected completion status=%h data=%h",
                           N, source, target, node, rsp_status[node], rsp_data[node]);
                if (rsp_ready) completed++;
                else stalled++;
            end
        end

        #1ps;
        for (int node = 0; node < N; node++) begin
            flit_t incoming, expected;
            logic [2:0] kind;
            int data_words;
            incoming = before_edge[(node+N-1)%N];
            kind = incoming[47:45];
            expected = incoming;
            if (fault[node])
                $fatal(1, "N=%0d src=%0d dst=%0d node=%0d link_fault input=%h",
                       N, source, target, node, incoming);
            if (accepted[node] && (incoming !== PERMIT || !active || node != source || sent != 0))
                $fatal(1, "N=%0d node=%0d unexpected cmd handshake", N, node);
            if (tx_next[node] != 0) begin
                data_words = (write_cmd == tx_reply[node]) ? 0 : words;
                if (tx_next[node] <= data_words) begin
                    expected = encode({DATA, 3'(tx_next[node]-1), 10'b0,
                                       payload[32*(tx_next[node]-1) +: 32]});
                    tx_next[node]++;
                end else begin
                    expected = PERMIT;
                    tx_next[node] = 0;
                end
            end else if (accepted[node]) begin
                expected = encode({REQ, 6'(source), 6'(target), 2'b0, write_cmd,
                                   3'(words-1), address, 2'd0});
                tx_next[node] = 1;
                tx_reply[node] = 0;
                sent++;
            end else if (incoming == PERMIT && link[node][47:45] == RSP) begin
                if (!active || node != target || replied != 0 || transferred != words)
                    $fatal(1, "N=%0d src=%0d dst=%0d node=%0d unexpected response injection",
                           N, source, target, node);
                expected = encode({RSP, 6'(target), 6'(source), 2'b0, write_cmd,
                                   3'(words-1), address, 2'd0});
                tx_next[node] = 1;
                tx_reply[node] = 1;
                replied++;
            end else if (kind == REQ || kind == RSP || kind == DATA) begin
                if (kind != DATA) begin
                    rx_kind[node] = kind;
                    rx_dst[node] = int'(incoming[38:33]);
                    rx_left[node] = (incoming[30] == (kind == RSP)) ? 0 : int'(incoming[29:27])+1;
                end else begin
                    if (rx_left[node] == 0) $fatal(1, "N=%0d node=%0d DATA without header", N, node);
                    rx_left[node]--;
                end
                if (rx_dst[node] == node) begin
                    expected = '0;
                    if (rx_left[node] == 0) begin
                        if (rx_kind[node] == REQ) request_received = 1;
                        else response_received = 1;
                    end
                end else begin
                    checked_bypass++;
                    if (kind == DATA) checked_data_bypass++;
                end
            end
            // Compare all 49 bits of the pre-edge input with the post-edge output.
            if (link[node] !== expected)
                $fatal(1, "N=%0d src=%0d dst=%0d node=%0d input=%h expected=%h got=%h",
                       N, source, target, node, incoming, expected, link[node]);
        end
        @(negedge clk);
        if (sent != 0) cmd_valid = '0;
        dev_ack = !dev_ack;
        rsp_ready = stalled >= 2;
    endtask

    task automatic transfer(input bit wr);
        write_cmd = wr;
        sent = 0;
        replied = 0;
        transferred = 0;
        completed = 0;
        stalled = 0;
        request_received = 0;
        response_received = 0;
        device_stalled = 0;
        rsp_ready = 0;
        active = 1;
        cmd_valid[source] = 1;
        for (int cycle = 0; cycle < 8*N+64 && completed == 0; cycle++) step();
        if (sent != 1 || replied != 1 || transferred != words || completed != 1)
            $fatal(1, "N=%0d src=%0d dst=%0d write=%b words=%0d sent=%0d replied=%0d transferred=%0d completed=%0d",
                   N, source, target, wr, words, sent, replied, transferred, completed);
        stalled = 0;
        active = 0;
        repeat (N) step();
    endtask

    initial begin
        repeat (2) @(negedge clk);
        for (int node = 0; node < N; node++)
            if (link[node] !== (node == 0 ? PERMIT : '0) || fault[node])
                $fatal(1, "N=%0d node=%0d invalid reset state", N, node);
        rst_n = 1;
        repeat (N) step();

        for (source = 0; source < N; source++) begin
            for (target = 0; target < N; target++) begin
                if (source == target) continue;
                for (words = 1; words <= 8; words += 7) begin
                    address = words == 1 ? 25'h0af8 : 25'h16aff8;
                    payload = '0;
                    for (int word = 0; word < words; word++)
                        payload[32*word +: 32] = 32'h9abc_def0 ^
                            (32'(source*N+target+1) * 32'h85eb_ca77) ^
                            (32'(words+word) * 32'h9e37_79b9);
                    transfer(1);
                    transfer(0);
                end
            end
        end

        // Across both directions each pair contributes four headers and nine data words.
        if (checked_bypass != 13*PAIRS*(N-2) ||
            checked_data_bypass != 9*PAIRS*(N-2))
            $fatal(1, "N=%0d unexpected bypass coverage flits=%0d DATA=%0d",
                   N, checked_bypass, checked_data_bypass);
        $display("PASS N=%0d transactions=%0d registered packet bypass flits=%0d (DATA=%0d)",
                 N, 4*PAIRS, checked_bypass, checked_data_bypass);
        $finish;
    end
endmodule
