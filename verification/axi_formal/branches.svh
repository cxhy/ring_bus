    `define LITE dut.core.cpu
    `define SLV dut.slave
    `define READER dut.core.reader
    `define LOCAL_NODE(n) (n.source <= COMPLETE && n.executor <= REPLY && \
        n.exec_index == 0 && !n.mem_quarantined && \
        (n.source != COMPLETE || n.rsp_ready) && \
        (n.executor != CHECK || !n.permitted || n.front.len == 0) && \
        (n.executor != ACCESS || (n.is_reg && n.front.len == 0)) && \
        (n.executor != REPLY || n.reply_status != 0 || n.front.len == 0) && \
        (n.tx != READ_OUT || (n.tx_index == 0 && n.front.len == 0)))

    wire interfaces_ok =
        (!`SLV.lite_awvalid || `SLV.wstate == W_LITE) &&
        (`SLV.rstate == R_ADDR || `SLV.rstate == R_REJECT || `SLV.lite_araddr[1:0] == 0) &&
        `SLV.rstate <= R_REJECT &&
        (`SLV.rstate == R_WAIT) == `LITE.have_ar &&
        (`SLV.rstate != R_SEND || (`SLV.lite_arready && `SLV.lite_araddr[1:0] == 0)) &&
        (`SLV.wstate != W_BEAT || `SLV.w_failed || `SLV.lite_awaddr[1:0] == 0) &&
        (`SLV.wstate != W_LITE || `SLV.lite_awaddr[1:0] == 0) &&
        `LITE.araddr[1:0] == 0 && `LITE.awaddr[1:0] == 0 &&
        (!`LITE.have_w || `LITE.full_strobe);
    wire cpu_ok = `CPU.outstanding.len == 0 && `CPU.cmd_error != 2 &&
        (`CPU.rx != READ_IN || (`CPU.rx_index == 0 && `CPU.rx_len == 0)) &&
        (`CPU.tx != WRITE_OUT || `CPU.tx_index == 0);
    wire roles_ok = !(`LITE.cmd_valid && `LITE.rsp_ready) && (`LITE.rsp_ready == (`CPU.source != AVAILABLE)) &&
        ((`IN.state == RESULT) == (`IN.dma_node.source != AVAILABLE)) &&
        ((`OUT.state == RESULT) == (`OUT.dma_node.source != AVAILABLE));
    assign guards = invariant && interfaces_ok && cpu_ok && roles_ok &&
        `LOCAL_NODE(`CPU) && `LOCAL_NODE(`IN.dma_node) && `LOCAL_NODE(`OUT.dma_node);

    assign legal_last = !(m0_axi_rvalid && m0_axi_rready) ||
        m0_axi_rlast == (`READER.beat_index == m0_axi_arlen);
    assign bounds = guards && !(m0_axi_arvalid && m0_axi_rready) &&
        (!(m0_axi_arvalid || m0_axi_rready) ||
         (`READER.beat_index <= m0_axi_arlen &&
          (`READER.owner_out ? (`OUT.read_req && m0_axi_arlen == `OUT.burst_len) :
                               (`IN.read_req && m0_axi_arlen == `IN.burst_len)))) &&
        (!`IN.read_beat || `IN.state != FETCH || `IN.beat_index < 4) &&
        (!`OUT.read_beat || `OUT.state != FETCH || `OUT.beat_index < 4);
