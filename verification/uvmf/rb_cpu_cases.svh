        task reject_burst(index_t first, int beats, bit [1:0] kind);
            cpu_addr_t addr = {6'd3,first,2'b00};
            word_t values[] = new[beats];
            bit [3:0] masks[] = new[beats];
            logic [1:0] bresp;
            logic [1:0] response[] = new[beats];
            foreach (values[i]) begin
                values[i] = 32'h8123_0000+i;
                masks[i] = 15;
                io.device[first+i] = ~values[i];
            end
            io.cpu_write(addr,kind,4'hd,values,masks,bresp);
            equal("rejected BRESP",bresp,2);
            foreach (values[i]) equal("rejected write",io.device[first+i],~values[i]);
            io.cpu_read(addr,kind,4'hb,values,response);
            foreach (values[i]) begin
                equal("rejected RRESP",response[i],2);
                equal("rejected RDATA",values[i],0);
            end
            mon.check_empty("rejected burst");
        endtask

        task drain_write(int last_at, bit skip_all);
            index_t first = 'h8100;
            int prefix = skip_all ? 0 : (last_at < 3 ? last_at : 3);
            word_t first_value = prefix != 0 ? 32'hcafe_0000 : 32'hdead_0000;
            for (int i=0; i<4; i++) io.device[first+i] = 32'hdead_0000+i;
            @(negedge io.clk);
            io.s_axi_awid = 4'he;
            io.s_axi_awaddr = {6'd3,first,2'b00};
            io.s_axi_awburst = INCR;
            io.s_axi_awlen = 3;
            io.s_axi_awvalid = 1;
            do @(posedge io.clk); while (!io.s_axi_awready);
            @(negedge io.clk);
            io.s_axi_awvalid = 0;
            for (int i=0; i<4; i++) begin
                index_t pos = first+i;
                io.s_axi_wdata = 32'hcafe_0000+i;
                io.s_axi_wstrb = skip_all ? 0 : 15;
                io.s_axi_wlast = i == last_at;
                io.s_axi_wvalid = 1;
                if (i < prefix) begin
                    mon.predict(CPU_REQ,{6'd3,pos},1,1);
                    mon.predict(DEVICE_WR,pos,io.s_axi_wdata);
                end
                do begin
                    @(posedge io.clk);
                    equal("B before AWLEN drained",io.s_axi_bvalid,0);
                end while (!io.s_axi_wready);
                @(negedge io.clk);
                io.s_axi_wvalid = 0;
            end
            do @(negedge io.clk); while (!io.s_axi_bvalid);
            for (int i=0; i<4; i++)
                equal("committed CPU prefix",io.device[first+i],
                      (i < prefix ? 32'hcafe_0000 : 32'hdead_0000)+i);
            mon.check_empty("drained CPU write");
            mon.predict(CPU_REQ,{6'd3,first},0,1);
            mon.predict(DEVICE_RD,first,first_value);
            rd({6'd3,first,2'b00},first_value);
            io.s_axi_bready = 1;
            @(posedge io.clk);
            equal("held BVALID",io.s_axi_bvalid,1);
            equal("held BID",io.s_axi_bid,4'he);
            equal("held BRESP",io.s_axi_bresp,skip_all ? 0 : 2);
            @(negedge io.clk);
            io.s_axi_bready = 0;
            mon.check_empty("read while B stalled");
        endtask

        task write_while_r_stalled();
            index_t src = 'h8200, dst = 'h8201;
            io.device[src] = 32'hb00c_9123;
            mon.predict(CPU_REQ,{6'd3,src},0,1);
            mon.predict(DEVICE_RD,src,32'hb00c_9123);
            @(negedge io.clk);
            io.s_axi_araddr = {6'd3,src,2'b00};
            io.s_axi_arid = 4'ha;
            io.s_axi_arlen = 0;
            io.s_axi_arburst = INCR;
            io.s_axi_arvalid = 1;
            do @(posedge io.clk); while (!io.s_axi_arready);
            @(negedge io.clk);
            io.s_axi_arvalid = 0;
            do @(negedge io.clk); while (!io.s_axi_rvalid);
            mon.predict(CPU_REQ,{6'd3,dst},1,1);
            mon.predict(DEVICE_WR,dst,32'h1234_9876);
            wr({6'd3,dst,2'b00},32'h1234_9876);
            io.s_axi_rready = 1;
            @(posedge io.clk);
            equal("held RVALID/RLAST",{io.s_axi_rvalid,io.s_axi_rlast},3);
            equal("held RID",io.s_axi_rid,4'ha);
            equal("held RRESP",io.s_axi_rresp,0);
            equal("held RDATA",io.s_axi_rdata,32'hb00c_9123);
            @(negedge io.clk);
            io.s_axi_rready = 0;
            mon.predict(CPU_REQ,{6'd3,dst},0,1);
            mon.predict(DEVICE_RD,dst,32'h1234_9876);
            rd({6'd3,dst,2'b00},32'h1234_9876);
            mon.check_empty("write while R stalled");
        endtask

        task cpu_cases();
            int reads = mon.errors[0];
            int writes = mon.errors[1];
            reject_burst('h8400,17,FIXED);
            reject_burst('h8500,3,WRAP);
            io.reserved_burst = 1;
            reject_burst('h8600,4,2'b11);
            io.reserved_burst = 0;
            reject_burst('h87ff,2,INCR);
            drain_write(1,0);
            drain_write(4,0);
            drain_write(3,1);
            write_while_r_stalled();
            equal("negative CPU R beats",mon.errors[0]-reads,26);
            equal("negative CPU B responses",mon.errors[1]-writes,6);
            `uvm_info("CPU_CASES",$sformatf("SLVERR R=%0d B=%0d, WLAST early/missing, zero strobes, B/R stalls",
                mon.errors[0]-reads,mon.errors[1]-writes),UVM_NONE)
        endtask
