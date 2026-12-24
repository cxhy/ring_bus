#include "Vhost_tb.h"
#include "ring_dma.h"
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <map>

extern "C" void submit_table(void *, int);
extern "C" void submit_last_word(void *, int);

static void require(bool valid, const char *why) {
    if (!valid) {
        std::cerr << "FAIL " << why << '\n';
        std::exit(1);
    }
}

struct Bus {
    Vhost_tb d;
    std::map<uint64_t,uint32_t> ddr;
    std::map<uint32_t,uint32_t> target;
    unsigned cycles = 0, reads = 0, writes = 0;
    uint64_t rd = 0, wr = 0;
    unsigned pending_r = 0, pending_w = 0, read_beat = 0;
    int error_beat = -1;
    bool hold_r = false, hold_b = false, pending_b = false;

    Bus() {
        d.cmd_valid = 0;
        d.rst_n = d.s_axi_awvalid = d.s_axi_wvalid = d.s_axi_arvalid = 0;
        d.m0_axi_rresp = d.m1_axi_bresp = d.m1_axi_bvalid = 0;
        d.s_axi_wstrb = 15;
        d.s_axi_bready = d.s_axi_rready = 1;
        tick();
        tick();
        d.rst_n = 1;
    }

    ~Bus() { d.final(); }

    void tick() {
        require(++cycles < 20000, "simulation deadline");
        d.clk = 0;
        d.m0_axi_arready = !pending_r;
        d.m0_axi_rvalid = pending_r && !hold_r;
        d.m0_axi_rresp = int(read_beat) == error_beat ? 2 : 0;
        d.m0_axi_rlast = pending_r == 1;
        if (pending_r) {
            require(ddr.count(rd), "unmapped DDR read");
            d.m0_axi_rdata = ddr.at(rd);
        }
        d.m1_axi_bvalid = pending_b && !hold_b;
        d.m1_axi_awready = !pending_w && !pending_b;
        d.m1_axi_wready = pending_w != 0;
        d.eval();
        if (d.reg_rd || d.mem_rd) {
            require(target.count(d.word_addr), "unmapped ring read");
            d.dev_rdata = target.at(d.word_addr);
            d.eval();
            ++reads;
        }
        if (d.reg_wr || d.mem_wr) {
            target[d.word_addr] = d.dev_wdata;
            ++writes;
        }
        require(!d.fault, "ring fault");
        if (d.m0_axi_arvalid && d.m0_axi_arready) {
            rd = d.m0_axi_araddr;
            read_beat = 0;
            pending_r = 1 + d.m0_axi_arlen;
            require((rd & 4095) + 4*pending_r <= 4096, "DDR read crosses page");
        }
        if (d.m0_axi_rvalid && d.m0_axi_rready) {
            --pending_r;
            ++read_beat;
            rd += 4;
        }
        if (d.m1_axi_awvalid && d.m1_axi_awready) {
            wr = d.m1_axi_awaddr;
            pending_w = 1 + d.m1_axi_awlen;
            require((wr & 4095) + 4*pending_w <= 4096, "DDR write crosses page");
        }
        if (d.m1_axi_bvalid && d.m1_axi_bready) pending_b = false;
        if (d.m1_axi_wvalid && d.m1_axi_wready) {
            require(d.m1_axi_wstrb == 15 && d.m1_axi_wlast == (pending_w == 1), "write beats");
            ddr[wr] = d.m1_axi_wdata;
            wr += 4;
            pending_b = --pending_w == 0;
        }
        bool cmd = d.cmd_valid && d.cmd_ready;
        bool aw = d.s_axi_awvalid && d.s_axi_awready;
        bool w = d.s_axi_wvalid && d.s_axi_wready;
        bool ar = d.s_axi_arvalid && d.s_axi_arready;
        d.clk = 1;
        d.eval();
        if (cmd) d.cmd_valid = 0;
        if (aw) d.s_axi_awvalid = 0;
        if (w) d.s_axi_wvalid = 0;
        if (ar) d.s_axi_arvalid = 0;
    }

    void peer(rb_dma_channel ch, rb_dma_reg reg, bool write, unsigned value, unsigned status = 0) {
        d.cmd_valid = 1;
        d.cmd_dst = ch;
        d.cmd_write = write;
        d.cmd_addr = reg / 4;
        d.cmd_word = write ? value : 0;
        do tick(); while (!d.rsp_valid);
        require(!d.cmd_valid && d.rsp_status == status, "peer response");
        require(d.rsp_word == (write || status ? 0u : value), "peer register value");
        tick();
    }

    uint32_t load(uint64_t addr, unsigned expected = 0) {
        d.s_axi_araddr = addr;
        d.s_axi_arvalid = 1;
        do tick(); while (!d.s_axi_rvalid);
        require(!d.s_axi_arvalid && d.s_axi_rresp == expected, "CPU read response");
        uint32_t result = d.s_axi_rdata;
        tick();
        return result;
    }
};

extern "C" bool host_write(void *ctx, uint64_t addr, uint32_t value) {
    Bus &b = *static_cast<Bus *>(ctx);
    auto &d = b.d;
    d.s_axi_awaddr = addr;
    d.s_axi_wdata = value;
    d.s_axi_awvalid = d.s_axi_wvalid = 1;
    do b.tick(); while (!d.s_axi_bvalid);
    require(!d.s_axi_awvalid && !d.s_axi_wvalid, "early write response");
    bool ok = d.s_axi_bresp == 0;
    b.tick();
    return ok;
}

extern "C" void ddr_store(void *ctx, uint64_t addr, uint32_t value) {
    static_cast<Bus *>(ctx)->ddr[addr] = value;
}

static void wait_done(Bus &b, rb_dma_channel channel, int index) {
    unsigned bit = 1u << (channel - 1);
    while (!(b.d.irq & bit)) b.tick();
    require(b.load(rb_dma_offset(channel, RB_STATUS)) == RB_DONE, "completion");
    require(b.load(rb_dma_offset(channel, RB_INDEX)) == unsigned(index), "index");
    require(b.load(rb_dma_offset(channel, RB_PROGRESS)) == 4, "progress");
    require(host_write(&b, rb_dma_offset(channel, RB_IRQ_STATUS), 1), "W1C");
    require(!(b.d.irq & bit), "IRQ still set");
}

static void check_missing_target() {
    Bus b;
    for (unsigned i = 0; i < 8; ++i) b.ddr[0x2000+4*i] = 20+i;
    for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
        rb_dma_desc task;
        require(rb_dma_prepare(&task, 63, 61, 0x1000, 0x2000, 32), "task");
        require(rb_dma_direct(host_write, &b, ch, &task), "missing target start");
        auto csr = [&](rb_dma_reg reg) { return b.load(rb_dma_offset(ch, reg)); };
        while (csr(RB_STATUS) == RB_BUSY) b.tick();
        require(csr(RB_STATUS) == RB_ERROR && csr(RB_ERR_CODE) == 6, "missing target status");
        require(csr(RB_ERR_RING_WORD) == 0x1000 && csr(RB_ERR_DDR_LO) == 0x2000,
                "missing target address");
        require(csr(RB_PROGRESS) == 0 && !b.reads && !b.writes, "missing target side effects");
        for (unsigned i = 0; i < 8; ++i)
            require(b.ddr.at(0x2000+4*i) == 20+i, "missing target changed DDR");
    }
}

static void check_stalled_responses() {
    Bus b;
    const auto offset = rb_dma_offset(RB_DMA_IN, RB_DDR_LO);
    b.d.s_axi_bready = 0;
    require(host_write(&b, offset, 1234), "stall B");
    require(b.load(offset) == 1234 && b.d.s_axi_bvalid && !b.d.s_axi_bresp,
            "read with B stalled");
    b.d.s_axi_bready = 1;
    b.tick();
    b.d.s_axi_rready = 0;
    require(b.load(offset) == 1234, "stall R");
    require(host_write(&b, offset, 5678), "write with R stalled");
    require(b.d.s_axi_rvalid && b.d.s_axi_rdata == 1234 && !b.d.s_axi_rresp, "stalled R changed");
    b.d.s_axi_rready = 1;
    b.tick();
    require(b.load(offset) == 5678, "read after releasing R");
}

static void check_peer() {
    Bus b;
    for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
        bool in = ch == RB_DMA_IN;
        unsigned mask = 1u << (ch - 1);
        auto write = [&](rb_dma_reg r, unsigned v, unsigned status = 0) {
            b.peer(ch, r, true, v, status);
        };
        auto read = [&](rb_dma_reg r, unsigned v) { b.peer(ch, r, false, v); };
        write(RB_IRQ_EN, 1);
        const uint64_t base = UINT64_MAX - 15;
        b.ddr[base] = 0xff0;
        b.ddr[base+4] = 0;
        b.ddr[base+8] = (3u << 25) | 0x1000;
        b.ddr[base+12] = 32;
        for (int i = 0; i < 4; ++i) {
            b.error_beat = i;
            require(rb_dma_list(host_write, &b, ch, base, 1), "list start");
            while (!(b.d.irq & mask)) b.tick();
            read(RB_STATUS, RB_ERROR);
            read(RB_ERR_CODE, 2);
            read(RB_ERR_DDR_LO, uint32_t(base));
            read(RB_ERR_DDR_HI, uint32_t(base >> 32));
            read(RB_ERR_RING_WORD, 0);
            read(RB_PROGRESS, 0);
            write(RB_IRQ_STATUS, 1);
            require(!(b.d.irq & mask), "peer clear failed");
        }
        b.error_beat = -1;
        for (unsigned i = 0; i < 8; ++i) b.ddr[0x2000+4*i] = in ? 100+i : 0;
        write(RB_DDR_LO, 0x2000);
        write(RB_NODE, 3);
        write(RB_RING_WORD, 0x1111);
        write(RB_LENGTH_BYTES, 32);
        b.hold_r = in;
        b.hold_b = !in;
        write(RB_CTRL, RB_DIRECT);
        while (in ? !b.pending_r : !b.pending_b) b.tick();
        for (auto r : {RB_CTRL, RB_DDR_LO, RB_DDR_HI, RB_LENGTH_BYTES, RB_NODE, RB_RING_WORD,
                       RB_DESC_LO, RB_DESC_HI, RB_DESC_COUNT}) {
            write(r, 1, 2);
            require(!host_write(&b, rb_dma_offset(ch, r), UINT32_MAX), "busy CPU write accepted");
        }
        write(RB_IRQ_EN, 0);
        write(RB_IRQ_STATUS, 1);
        read(RB_STATUS, RB_BUSY);
        read(RB_PROGRESS, 0);
        read(RB_LENGTH_BYTES, 32);
        b.hold_r = b.hold_b = false;
        while (b.load(rb_dma_offset(ch, RB_STATUS)) == RB_BUSY) b.tick();
        require(!(b.d.irq & mask), "masked IRQ");
        read(RB_PROGRESS, 32);
        read(RB_STATUS, RB_DONE);
        read(RB_IRQ_STATUS, 1);
        write(RB_IRQ_EN, 1);
        require(b.d.irq & mask, "unmasked IRQ");
        write(RB_IRQ_STATUS, 1);
        read(RB_IRQ_STATUS, 0);
        for (unsigned i = 0; i < 8; ++i)
            require((in ? b.target.at(0x1111+i) : b.ddr.at(0x2000+4*i)) == 100+i, "peer data");
    }
    require(b.writes == 8 && b.reads == 8, "unwanted peer side effects");
    std::cout << "PASS NODES=4 peer CSR, busy writes, IRQ, descriptor RRESP beats 0..3\n";
}

int main() {
    if (HOST_NODES == 4) {
        check_peer();
        return 0;
    }
    require(HOST_NODES == 63, "unexpected host configuration");
    Bus b;
    const uint64_t src = 0x1fffffff8, dst = 0x400000ff4;
    for (unsigned i = 0; i < 21; ++i) b.ddr[src+4*i] = 0xa5123400+i;
    submit_table(&b, 0);
    wait_done(b, RB_DMA_IN, 1);
    require(b.writes == 21 && b.target.size() == 21, "device writes");
    for (unsigned i = 0; i < 21; ++i)
        require(b.target.at(i==20 ? 0x28 : 0x1ffc+i) == 0xa5123400+i, "target data");
    submit_table(&b, 1);
    wait_done(b, RB_DMA_OUT, 1);
    require(b.reads == 21, "device reads");
    for (unsigned i = 0; i < 21; ++i)
        require(b.ddr.at(dst+4*i) == 0xa5123400+i, "DDR round trip");
    b.ddr[UINT64_MAX-3] = 0xfaced00d;
    submit_last_word(&b, 0);
    wait_done(b, RB_DMA_IN, 0);
    require(b.load((UINT64_C(62)<<27) | 0x7fffffc) == 0xfaced00d, "last ring word");
    b.ddr[UINT64_MAX-3] = 0;
    submit_last_word(&b, 1);
    wait_done(b, RB_DMA_OUT, 0);
    require(b.ddr.at(UINT64_MAX-3) == 0xfaced00d, "last DDR word");
    require(b.load(UINT64_C(61)<<27, 2) == 0, "hole in ring");
    check_missing_target();
    check_stalled_responses();
    std::cout << "PASS C11 list and direct round trips, 63 IDs with holes, final words and IRQ\n";
}
