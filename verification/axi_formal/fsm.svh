    `define CPU dut.core.cpu.cpu_node
    `define IN dut.core.dma_in
    `define OUT dut.core.dma_out
    `define SOURCE(n) (!n.broadcast && n.source != WAIT_SYNC && n.source != NEXT_LEG)
    `define DIRECTION(n, is_write) (n.source != WAIT_RSP || n.outstanding.wr == is_write)

    `define QUEUE(ch, n, tag) \
        if (1) begin : tag \
            wire [2:0] used = 3'($countones(n.queued)); \
            wire [4:0] slot [4]; \
            wire [3:0] valid; \
            for (genvar i=0; i<4; i++) begin \
                wire live = {1'b0, 2'(i - n.head)} < used; \
                wire receiving_write = n.rx == WRITE_IN && n.tail == i; \
                wire [5:0] peer = n.requests[i].peer; \
                wire [4:0] mask = 5'd1 << peer; \
                assign slot[i] = live ? mask : 0; \
                assign valid[i] = !(live || receiving_write) || (peer < 5 && peer != n.ID && \
                    (n.requests[i].addr[24:12] != 0 || n.requests[i].len == 0) && \
                    (!receiving_write || (mask & n.queued) == 0)); \
            end \
            wire [7:0] ok; \
            assign ok[0] = n.tail == 2'(n.head + used); \
            assign ok[1] = n.queued == (slot[0] | slot[1] | slot[2] | slot[3]); \
            assign ok[2] = &valid; \
            assign ok[3] = n.executor == CHECK || used != 0; \
            assign ok[4] = n.tx != READ_OUT || n.executor == REPLY; \
            assign ok[5] = n.executor != ACCESS || (n.is_reg && n.exec_index == 0 && \
                (!n.front.wr || ch.csr != 0 || !ch.busy)); \
            assign ok[6] = (ch.state != COMMAND && ch.state != LOAD) || n.cmd_error == 0; \
            assign ok[7] = n.tx == RELAY || n.rx == HEADER || n.rx == RETURN_IN; \
        end

    `QUEUE(`IN, `IN.dma_node, qin)
    `QUEUE(`OUT, `OUT.dma_node, qout)

    assign invariant = (&qin.ok) && (&qout.ok) &&
        `IN.state != STORE && `OUT.state != LOAD &&
        `SOURCE(`CPU) && `SOURCE(`IN.dma_node) && `SOURCE(`OUT.dma_node) &&
        `CPU.executor != ACCESS && `CPU.tx != READ_OUT &&
        (`CPU.executor != REPLY || `CPU.reply_status != 0) &&
        `DIRECTION(`IN.dma_node, 1'b1) && `DIRECTION(`OUT.dma_node, 1'b0) &&
        `IN.dma_node.rx != READ_IN && `OUT.dma_node.rx != RETURN_IN &&
        `OUT.dma_node.tx != WRITE_OUT;

    assign witness_in = prev_dma_in_state == IDLE && `IN.state == PLAN;
    assign witness_out = prev_dma_out_state == IDLE && `OUT.state == PLAN;
