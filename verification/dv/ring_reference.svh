// Independent predictions for successful operations on one tapped device.
// Call before issuing the corresponding transaction, in each stream's order.
class ring_reference;
    local ring_scoreboard sb;
    local int unsigned node;

    function new(ring_scoreboard sb, int unsigned node);
        if (sb == null || !(node inside {[3:62]}))
            `uvm_fatal("RB_REFERENCE", "Missing scoreboard or invalid business node")
        this.sb = sb;
        this.node = node;
    endfunction

    local function void put(stream_t stream, ring_addr addr = 0, ring_word data = 0,
                            int unsigned beats = 0, bit last = 0);
        if (sb.enable[stream]) sb.predict(stream, addr, data, beats, last);
    endfunction

    function void cpu(bit wr, int unsigned first, ring_word words[]);
        if (words.size() == 0 || first >= 1<<25 || words.size() > (1<<25)-first)
            `uvm_fatal("RB_REFERENCE", "Invalid CPU word range")
        foreach (words[i]) begin
            put(CPU_REQ, (node << 25) + first + i, wr, 1);
            put(wr ? DEVICE_WR : DEVICE_RD, first+i, words[i]);
        end
    endfunction

    function void descriptor(ring_addr addr, ring_job job);
        put(DDR_AR, addr, 0, 4);
        put(DDR_R, 0, job.ddr[31:0]);
        put(DDR_R, 0, job.ddr[63:32]);
        put(DDR_R, 0, (job.node << 25) | job.first);
        put(DDR_R, 0, job.bytes, 0, 1);
    endfunction

    function void dma(ring_dir dir, ring_job job, ring_word words[]);
        int unsigned i = 0;
        if (job.node != node || job.bytes == 0 || job.bytes != 4*words.size())
            `uvm_fatal("RB_REFERENCE", "Payload does not match DMA job")
        while (i < words.size()) begin
            int unsigned n = 1;
            ring_addr addr = job.ddr + 4*i;
            int unsigned first = job.first + i;
            while (n < 8 && i+n < words.size() && (first+n)%4096 != 0 && (addr+4*n)%4096 != 0)
                n++;
            put(dir == RB_IN ? DDR_AR : DDR_AW, addr, 0, n);
            put(dir == RB_IN ? IN_REQ : OUT_REQ, (node << 25) + first, dir == RB_IN, n);
            for (int k=0; k<n; k++) begin
                put(dir == RB_IN ? DDR_R : DDR_W, 0, words[i+k], 0, k == n-1);
                put(dir == RB_IN ? DEVICE_WR : DEVICE_RD, first+k, words[i+k]);
            end
            if (dir == RB_OUT) put(DDR_B);
            i += n;
        end
    endfunction
endclass
