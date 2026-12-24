    bit [63:0] read_addr;
    bit [8:0] read_left;

    bit [2:0] ar_wait, aw_wait;
    typedef enum bit [1:0] {AW_FIRST, SAME_EDGE, W_FIRST} order_t;
    order_t order;
    bit w_gap;
    always @(posedge clk) begin
        if (!rst_n || m0_axi_arready) ar_wait <= 0;
        else if (m0_axi_arvalid) ar_wait <= ar_wait+1;
        if (!rst_n || aw_fire) aw_wait <= 0;
        else if (m1_axi_awvalid && aw_wait < 3) aw_wait <= aw_wait+1;
        if (!rst_n) order <= AW_FIRST;
        else if (b_fire) order <= order.next();
        w_gap <= rst_n && w_fire && !m1_axi_wlast;
        if (rst_n && aw_fire)
            m1_axi_bresp <= (inject_b && m1_axi_awaddr == error_addr) ? 2 : 0;
    end

    assign m0_axi_rid = bad_rid ? 4'hf : 0;
    assign m0_axi_arready = rst_n && read_left == 0 && ar_wait >= 2;
    assign m0_axi_rvalid = rst_n && read_left != 0 && !hold_r;
    assign m0_axi_rlast = read_left == 1;
    assign m0_axi_rresp = (inject_r && read_addr == error_addr) ? 2 : 0;
    always @(negedge clk) m0_axi_rdata = ddr.exists(read_addr) ? ddr[read_addr] : 'x;
    assign m1_axi_bid = bad_bid ? 4'hf : 0;
    assign m1_axi_bvalid = rst_n && aw_seen && w_done && !hold_b;
    assign m1_axi_awready = rst_n && !aw_seen && (order == W_FIRST ? w_done : aw_wait >= 3);
    assign m1_axi_wready = rst_n && !w_done && !w_gap &&
                           (order == W_FIRST || aw_seen || (order == SAME_EDGE && m1_axi_awready));

    always @(posedge clk) begin
        if (!rst_n) begin
            read_left <= 0;
        end else begin
            if (m0_axi_arvalid && m0_axi_arready) begin
                read_addr <= m0_axi_araddr;
                read_left <= 9'(m0_axi_arlen)+1;
            end
            if (m0_axi_rvalid && m0_axi_rready) begin
                read_addr <= read_addr+4;
                read_left <= read_left-1;
            end
        end
    end

    initial begin
        s_axi_awvalid = 0;
        s_axi_arvalid = 0;
        s_axi_wvalid = 0;
        s_axi_bready = 0;
        s_axi_rready = 0;
        {s_axi_awlock,s_axi_arlock} = 0;
        {s_axi_awprot,s_axi_arprot} = 0;
        {s_axi_awcache,s_axi_arcache} = 'h33;
        {s_axi_awregion,s_axi_arregion} = 'h57;
        {s_axi_awqos,s_axi_arqos} = 'h8a;
        s_axi_awsize = 2;
        s_axi_arsize = 2;
    end

    task automatic cpu_write(input bit [32:0] a, input bit [1:0] burst, input bit [3:0] id,
                             input logic [31:0] data[], input bit [3:0] masks[],
                             output logic [1:0] response);
        fork
            begin
                repeat ($urandom_range(4)+1) @(negedge clk);
                s_axi_awid = id;
                s_axi_awaddr = a;
                s_axi_awlen = data.size()-1;
                s_axi_awburst = burst;
                s_axi_awvalid = 1;
                do @(posedge clk); while (!s_axi_awready);
                @(negedge clk);
                s_axi_awvalid = 0;
            end
            begin
                repeat ($urandom_range(4)+1) @(negedge clk);
                foreach (data[i]) begin
                    s_axi_wdata = data[i];
                    s_axi_wstrb = masks[i];
                    s_axi_wlast = i == data.size()-1;
                    s_axi_wvalid = 1;
                    do @(posedge clk); while (!s_axi_wready);
                    @(negedge clk);
                    s_axi_wvalid = 0;
                end
            end
        join
        do @(negedge clk); while (!s_axi_bvalid);
        repeat ($urandom_range(3)) @(negedge clk);
        s_axi_bready = 1;
        @(posedge clk);
        if (!s_axi_bvalid || s_axi_bid !== id) $fatal(1,"CPU BID");
        response = s_axi_bresp;
        @(negedge clk);
        s_axi_bready = 0;
    endtask

    task automatic cpu_read(input bit [32:0] a, input bit [1:0] burst, input bit [3:0] id,
                            ref logic [31:0] data[], ref logic [1:0] response[]);
        @(negedge clk);
        s_axi_arid = id;
        s_axi_araddr = a;
        s_axi_arlen = data.size()-1;
        s_axi_arburst = burst;
        s_axi_arvalid = 1;
        do @(posedge clk); while (!s_axi_arready);
        @(negedge clk);
        s_axi_arvalid = 0;
        foreach (data[i]) begin
            do @(negedge clk); while (!s_axi_rvalid);
            repeat ($urandom_range(3)) @(negedge clk);
            s_axi_rready = 1;
            @(posedge clk);
            if (!s_axi_rvalid || s_axi_rid !== id || s_axi_rlast !== (i == data.size()-1))
                $fatal(1,"CPU RID/LAST beat %0d",i);
            data[i] = s_axi_rdata;
            response[i] = s_axi_rresp;
            @(negedge clk);
            s_axi_rready = 0;
        end
    endtask
