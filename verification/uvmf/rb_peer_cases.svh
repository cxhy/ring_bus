        task peer_command(bit [2:0] op, bit [5:0] dst, index_t addr, bit [2:0] len,
                          bit [38:0] data, bit [1:0] status, word_t expected = 0);
            int cycles = 0;
            if (dst == 4 || op == 2)
                mon.predict(PEER_RETURN,{6'd4,addr},op != 0,len+1);
            @(negedge io.clk);
            io.cmd_valid = 1;
            io.cmd_op = op;
            io.cmd_dst = dst;
            io.cmd_addr = addr;
            io.cmd_len = len;
            io.cmd_wdata = data;
            do @(posedge io.clk); while (io.cmd_ready !== 1'b1);
            @(negedge io.clk);
            io.cmd_valid = 0;
            while (!io.rsp_valid && cycles < 200) begin
                if (op == 3 && cycles == 3) begin
                    @(posedge io.clk);
                    if (io.ring_out[47:0] !== {3'd5,6'd3,data+39'd4})
                        `uvm_fatal("SYNC","incorrect timestamp on returning SYNC")
                end
                @(negedge io.clk);
                cycles++;
            end
            if (op == 3) begin
                equal("SYNC return latency",cycles,4);
                if (io.time_ticks !== data+39'd4) `uvm_fatal("SYNC","counter did not wrap")
            end
            repeat (3) begin
                equal("peer response held",{io.rsp_valid,io.cmd_ready,io.rsp_status},{2'b10,status});
                if (io.rsp_rdata !== {224'b0,expected})
                    `uvm_fatal("PEER_DATA",$sformatf("peer read got %h expected %h",io.rsp_rdata,expected))
                @(negedge io.clk);
            end
            io.rsp_ready = 1;
            @(posedge io.clk);
            equal("peer handshake",{io.rsp_valid,io.rsp_status},{1'b1,status});
            if (io.rsp_rdata !== {224'b0,expected}) `uvm_fatal("PEER_DATA","data changed on handshake")
            @(negedge io.clk);
            io.rsp_ready = 0;
            equal("peer response retired",io.rsp_valid,0);
            mon.check_empty("peer command");
        endtask

        task peer_cases();
            peer_command(0,0,0,0,0,2);
            peer_command(0,0,'h2000,7,0,2);
            peer_command(1,0,'h1000,7,32'h55aa,2);
            for (int node=1; node<=2; node++) begin
                word_t value = 32'hbaad_1234 + node;
                direction_t ch = node == 1 ? DMA_IN : DMA_OUT;
                peer_command(1,6'(node),2,0,value,0);
                // Same low address as DDR_LO. The denied burst must drain without a CSR write.
                peer_command(1,6'(node),'h1002,7,{7'b0,~value},2);
                peer_command(0,6'(node),'h1002,7,0,2);
                rd(base(ch)+8,value);
                peer_command(0,6'(node),2,0,0,0,value);
            end
            peer_command(0,3,0,0,0,1);
            peer_command(1,4,'h2000,7,32'h55aa,2);
            peer_command(2,63,2,0,32'h789a_bcde,2);
            rd(base(DMA_IN)+8,32'h789a_bcde);
            rd(base(DMA_OUT)+8,32'h789a_bcde);
            peer_command(3,63,0,0,39'h7f_ffff_fffe,0);
            `uvm_info("PEER_CASES","remote CSR, missing node, broadcast, SYNC wrap and stalled responses",UVM_NONE)
        endtask
