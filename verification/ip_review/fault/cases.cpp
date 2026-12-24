#include "Vaxi4_tb.h"
#include "ring_dma.h"
#include "verilated_vcd_c.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

constexpr uint32_t first_word = 0x1000;
constexpr uint32_t fresh = 0xfa000000;
constexpr uint32_t previous = 0xba000000;
constexpr uint64_t old_addr = 0x10000;
constexpr uint64_t new_addr = 0x20000;
constexpr unsigned window = 256;

struct Bench {
    Vaxi4_tb d;
    VerilatedVcdC trace;
    unsigned cycle = 0, accesses = 0, read_beats = 0, write_responses = 0;
    std::vector<uint32_t> written;
    bool tracing;

    explicit Bench(const char *path) : tracing(path != nullptr) {
        if (tracing) {
            Verilated::traceEverOn(true);
            d.trace(&trace, 8);
            trace.open(path);
        }
        d.clk = 0;
        d.s_axi_awsize = d.s_axi_arsize = 2;
        d.s_axi_awburst = d.s_axi_arburst = 1;
        d.s_axi_awlen = d.s_axi_arlen = 0;
        d.s_axi_awid = d.s_axi_arid = 0;
        d.s_axi_bready = d.s_axi_rready = 1;
        d.s_axi_wlast = 1;
        d.s_axi_wstrb = 15;
        d.permitted = 1;
        d.rd_data = fresh;
        reset();
    }

    ~Bench() {
        d.final();
        if (tracing) trace.close();
    }

    void require(bool value, const char *what) const {
        if (!value) throw std::runtime_error(std::string(what) + " at edge " + std::to_string(cycle));
    }

    void tick() {
        require(cycle < 5000, "watchdog");
        d.clk = 0;
        d.eval();
        ++cycle;
        if (tracing) trace.dump(d.contextp()->time());
        if (d.rst_n && d.mem_wr) {
            ++accesses;
            require(d.word_addr == first_word + written.size(), "unexpected target address");
            if (d.ack) {
                std::cout << cycle << " write word=" << std::hex << d.word_addr
                          << " data=" << d.wr_data << std::dec << " rsp=" << unsigned(d.dev_rsp) << '\n';
                if (!d.dev_rsp) written.push_back(d.wr_data);
            }
        }
        if (d.rst_n && d.m0_axi_rready && d.m0_axi_rvalid) {
            ++read_beats;
            std::cout << cycle << " R data=" << std::hex << d.m0_axi_rdata << std::dec
                      << " last=" << unsigned(d.m0_axi_rlast) << " resp=" << unsigned(d.m0_axi_rresp) << '\n';
        }
        if (d.rst_n && d.m1_axi_bready && d.m1_axi_bvalid) {
            ++write_responses;
            std::cout << cycle << " B resp=" << unsigned(d.m1_axi_bresp) << '\n';
        }
        if (d.damage)
            std::cout << cycle << " return=" << std::hex << d.returned << " xor=" << d.damage << std::dec << '\n';
        auto old_irq = d.irq;
        d.contextp()->timeInc(500);
        d.clk = 1;
        d.eval();
        if (!old_irq && d.irq) std::cout << cycle << " IRQ\n";
        if (tracing) trace.dump(d.contextp()->time());
        d.contextp()->timeInc(500);
    }

    void reset() {
        d.reset_target = 0;
        d.rst_n = 0;
        d.s_axi_awvalid = d.s_axi_wvalid = d.s_axi_arvalid = 0;
        d.m0_axi_arready = d.m0_axi_rvalid = d.m1_axi_awready = d.m1_axi_wready = d.m1_axi_bvalid = 0;
        d.m0_axi_rid = d.m1_axi_bid = d.m0_axi_rresp = d.m1_axi_bresp = 0;
        d.damage = d.dev_rsp = 0;
        d.ack = 1;
        tick();
        std::cout << cycle << " reset\n";
        require(!d.irq && !d.link_fault && !d.target_fault, "reset effects");
        d.rst_n = 1;
    }

    void write(uint64_t addr, uint32_t value) {
        d.s_axi_awaddr = addr;
        d.s_axi_wdata = value;
        d.s_axi_awvalid = d.s_axi_wvalid = 1;
        do {
            d.eval();
            bool aw = d.s_axi_awready;
            bool w = d.s_axi_wready;
            tick();
            if (aw) d.s_axi_awvalid = 0;
            if (w) d.s_axi_wvalid = 0;
        } while (d.s_axi_awvalid || d.s_axi_wvalid);
        while (!d.s_axi_bvalid) tick();
        require(d.s_axi_bresp == 0, "CPU B");
        tick();
    }

    void read_address(uint64_t addr) {
        d.s_axi_araddr = addr;
        d.s_axi_arvalid = 1;
        d.eval();
        while (!d.s_axi_arready) tick();
        tick();
        d.s_axi_arvalid = 0;
    }

    uint32_t read_data() {
        while (!d.s_axi_rvalid) tick();
        require(!d.s_axi_rresp && d.s_axi_rlast, "CPU R");
        auto data = d.s_axi_rdata;
        tick();
        return data;
    }

    uint32_t read(uint64_t addr) {
        read_address(addr);
        return read_data();
    }

    void reset_token(bool local) {
        while (((d.ring_out >> 45) & 7) != 1) tick();
        if (local) {
            d.reset_target = 1;
            tick();
            d.reset_target = 0;
            std::cout << cycle << " target-only reset on TOKEN\n";
            read_address(uint64_t(3) << 27);
            auto begin = cycle;
            for (unsigned i = 0; i < window; ++i) {
                require(!d.ring_out && !d.returned && !d.link_fault && !d.target_fault &&
                        !d.s_axi_rvalid && !d.reg_rd, "unexpected progress after token loss");
                tick();
            }
            std::cout << begin+1 << ".." << cycle << " no token, no CPU data, no fault\n";
        }
        reset();
        require(read(uint64_t(3) << 27) == fresh, "global reset failed to restore ring");
        std::cout << cycle << " CPU read complete\n";
    }

    static bool store(void *ctx, uint64_t addr, uint32_t value) {
        static_cast<Bench *>(ctx)->write(addr, value);
        return true;
    }

    void start(rb_dma_channel ch, uint64_t addr, unsigned words) {
        rb_dma_desc task{};
        require(rb_dma_prepare(&task, 5, 3, first_word, addr, 4 * words), "prepare");
        write(rb_dma_offset(ch, RB_IRQ_EN), 1);
        require(rb_dma_direct(store, this, ch, &task), "launch");
        require(d.irq == 0, "premature IRQ");
        if (ch == RB_DMA_IN) {
            while (!d.m0_axi_arvalid) tick();
            require(d.m0_axi_arid == 0 && d.m0_axi_araddr == addr && d.m0_axi_arlen == words - 1, "AR fields");
        } else {
            while (!(d.m1_axi_awvalid && d.m1_axi_wvalid)) tick();
            require(d.m1_axi_awid == 0 && d.m1_axi_awaddr == addr && d.m1_axi_awlen == 0 &&
                    d.m1_axi_wlast && d.m1_axi_wdata == fresh, "AW/W fields");
        }
    }

    void accept_address(rb_dma_channel ch) {
        if (ch == RB_DMA_IN) d.m0_axi_arready = 1;
        else d.m1_axi_awready = d.m1_axi_wready = 1;
        tick();
        std::cout << cycle << (ch == RB_DMA_IN ? " AR" : " AW/W") << " accepted\n";
        d.m0_axi_arready = d.m1_axi_awready = d.m1_axi_wready = 0;
        require(ch == RB_DMA_IN ? d.m0_axi_rready : d.m1_axi_bready, "response slot");
    }

    void rbeat(uint32_t word, bool last, unsigned resp = 0) {
        require(d.m0_axi_rready, "R not accepted");
        d.m0_axi_rvalid = 1;
        d.m0_axi_rdata = word;
        d.m0_axi_rlast = last;
        d.m0_axi_rresp = resp;
        tick();
        d.m0_axi_rvalid = 0;
    }

    void result(rb_dma_channel ch, unsigned bytes, unsigned error) {
        while (!d.irq) tick();
        require(d.irq == ch && !d.link_fault && !d.target_fault, "IRQ or fault");
        auto status = read(rb_dma_offset(ch, RB_STATUS));
        auto progress = read(rb_dma_offset(ch, RB_PROGRESS));
        auto code = read(rb_dma_offset(ch, RB_ERR_CODE));
        std::cout << cycle << " status=" << status << " progress=" << progress << " code=" << code << '\n';
        require(status == (error ? RB_ERROR : RB_DONE) && progress == bytes && code == error, "DMA result");
    }

    void observe_busy(unsigned edges) {
        auto begin = cycle;
        while (cycle - begin < edges) {
            tick();
            require(!d.irq && !d.link_fault && !d.target_fault, "unexpected event while stalled");
        }
        std::cout << begin + 1 << ".." << cycle << " no IRQ or link fault\n";
        require(read(rb_dma_offset(RB_DMA_IN, RB_STATUS)) == RB_BUSY, "expected BUSY");
    }

    void reset_crossing(rb_dma_channel ch, bool stale) {
        start(ch, old_addr, 1);
        accept_address(ch);
        reset();
        start(ch, new_addr, 1);
        accept_address(ch);
        if (ch == RB_DMA_IN) {
            rbeat(stale ? previous : fresh, true);
            if (stale) {
                d.m0_axi_rdata = fresh;
                d.m0_axi_rvalid = 1;
            }
            result(ch, 4, 0);
            require(written == std::vector<uint32_t>{stale ? previous : fresh}, "unexpected payload");
            require(read_beats == 1 && !d.m0_axi_rready, "next R consumed");
        } else {
            d.m1_axi_bresp = stale ? 0 : 2;
            d.m1_axi_bvalid = 1;
            tick();
            d.m1_axi_bvalid = stale;
            d.m1_axi_bresp = 2;
            result(ch, stale ? 4 : 0, stale ? 0 : 3);
            require(write_responses == 1 && !d.m1_axi_bready, "next B consumed");
        }
    }

    void nested(bool timeout, bool independent) {
        d.ack = 0;
        while (((d.ring_out >> 45) & 7) != 2) tick();
        require(((d.ring_out >> 39) & 63) == 1, "DMA request");
        read_address(uint64_t(3) << 27);
        // Illegal device dependency: a memory write waits for a queued
        // CPU read on the same target before it can produce an ACK.
        unsigned queued = 0;
        bool first = true;
        for (unsigned i = 0; i < window; ++i) {
            if (((d.ring_out >> 33) & 0x7fff) == ((2 << 12) | 3)) queued = cycle+1;
            if (d.mem_wr && first) {
                first = false;
                std::cout << cycle+1 << " memory waiting\n";
            }
            d.ack = independent ? d.mem_wr : d.reg_rd;
            if (d.reg_rd) break;
            require(!d.s_axi_rvalid && !d.link_fault && !d.target_fault, "nested event");
            tick();
        }
        require(queued && !first, "queued CPU request or memory stall missing");
        std::cout << queued << " CPU request sampled at target\n";
        if (independent) {
            require(d.reg_rd && written.size() == 4, "independent ACK did not unblock CSR");
            std::cout << cycle+1 << " CSR after independent ACK\n";
        } else if (timeout) {
            require(d.reg_rd && accesses == 4 && written.empty(), "target timeout did not unblock CSR");
            std::cout << cycle+1 << " CSR after timeout\n";
        } else {
            require(!d.reg_rd && d.mem_wr && !d.irq && written.empty(), "no wait cycle");
            std::cout << cycle+1 << " external ACK override\n";
            d.ack = 1;
        }
        require(read_data() == fresh, "queued CPU R");
        std::cout << cycle << " CPU read complete\n";
        result(RB_DMA_IN, timeout ? 0 : 16, timeout ? 7 : 0);
        require(written.size() == (timeout ? 0 : 4), "nested data");
    }

    void descriptor(bool early, bool protected_reader) {
        constexpr uint64_t table = 0x30000;
        write(rb_dma_offset(RB_DMA_IN, RB_IRQ_EN), 1);
        // Direct-mode configuration must not be mistaken for descriptor data.
        write(rb_dma_offset(RB_DMA_IN, RB_LENGTH_BYTES), 16);
        require(rb_dma_list(store, this, RB_DMA_IN, table, 1), "start list");
        while (!d.m0_axi_arvalid) tick();
        require(d.m0_axi_araddr == table && d.m0_axi_arlen == 3, "descriptor AR");
        accept_address(RB_DMA_IN);
        rbeat(new_addr, false);
        rbeat(0, false);
        rbeat((3u << 25) | first_word, early);
        if (!early) rbeat(4, true);
        if (early && protected_reader) {
            result(RB_DMA_IN, 0, 2);
            require(!d.m0_axi_arvalid && written.empty(), "issued truncated descriptor");
            require(read(rb_dma_offset(RB_DMA_IN, RB_ERR_DDR_LO)) == table, "wrong descriptor address");
            return;
        }
        unsigned words = early ? 4 : 1;
        while (!d.m0_axi_arvalid) tick();
        require(d.m0_axi_araddr == new_addr && d.m0_axi_arlen + 1u == words, "payload AR");
        accept_address(RB_DMA_IN);
        for (unsigned i = 0; i < words; ++i) rbeat(fresh+i, i+1 == words);
        result(RB_DMA_IN, 4 * words, 0);
        require(written.size() == words, "descriptor size");
    }

    void payload(const std::string &test, bool protected_reader) {
        const bool prefill = test == "early" || test == "normal" || test == "missing";
        require(prefill || test == "stall" || test == "drain_error" || test == "nested" || test == "independent" ||
                test == "nested_timeout" || test == "partial" || test == "slow" ||
                test == "timeout" || test == "drop" || test == "parity", "unknown test");
        if (prefill) {
            start(RB_DMA_IN, old_addr, 4);
            accept_address(RB_DMA_IN);
            for (unsigned i = 0; i < 4; ++i) rbeat(previous + i, i == 3);
            result(RB_DMA_IN, 16, 0);
            require(written == std::vector<uint32_t>{previous, previous+1, previous+2, previous+3}, "prefill");
            written.clear();
        }
        start(RB_DMA_IN, new_addr, 4);
        if (test == "stall") {
            observe_busy(window);
            require(d.m0_axi_arvalid && d.m0_axi_araddr == new_addr && written.empty(), "AR hold");
        }
        accept_address(RB_DMA_IN);
        for (unsigned i = 0; i < 4; ++i) {
            rbeat(fresh + i, test == "early" || (i == 3 && test != "missing"),
                  test == "drain_error" && i == 1 ? 2 : 0);
            if (test == "early") break;
        }
        if (test == "missing") {
            observe_busy(window);
            require(written.empty(), "write before late RLAST");
            rbeat(0xdeadcafe, true);
        }
        if (test == "drain_error" || (protected_reader && (test == "early" || test == "missing"))) {
            result(RB_DMA_IN, 0, 3);
            require(written.empty(), "issued failed DDR data");
            return;
        }
        if (test == "nested" || test == "independent" || test == "nested_timeout") {
            nested(test == "nested_timeout", test == "independent");
            return;
        }
        if (test == "partial") {
            while (written.size() < 2) tick();
            require(d.mem_wr && d.word_addr == first_word+2, "third word");
            d.dev_rsp = 2;
            tick();
            d.dev_rsp = 0;
            result(RB_DMA_IN, 0, 7);
            require(written == std::vector<uint32_t>{fresh, fresh+1}, "partial write prefix");
            return;
        }
        if (test == "slow" || test == "timeout") {
            d.ack = 0;
            while (!d.mem_wr) tick();
            if (test == "slow") {
                observe_busy(window);
                require(d.mem_wr && d.word_addr == first_word && written.empty(), "lost stalled target");
                d.ack = 1;
            } else {
                auto begin = cycle;
                while (d.mem_wr) tick();
                require(cycle - begin == 4, "timeout cycles");
                std::cout << begin+1 << ".." << cycle << " target timeout\n";
                d.ack = 1;
                result(RB_DMA_IN, 0, 7);
                start(RB_DMA_IN, new_addr, 1);
                accept_address(RB_DMA_IN);
                rbeat(fresh, true);
                result(RB_DMA_IN, 0, 7);
                require(accesses == 4 && written.empty(), "quarantine");
                require(read(uint64_t(3) << 27) == fresh, "target CSR blocked");
                reset();
                start(RB_DMA_IN, new_addr, 1);
                accept_address(RB_DMA_IN);
                rbeat(fresh, true);
                result(RB_DMA_IN, 4, 0);
                require(written == std::vector<uint32_t>{fresh}, "quarantine reset");
                return;
            }
        }
        if (test == "drop" || test == "parity") {
            while (((d.returned >> 45) & 7) != 3) tick();
            require(((d.returned >> 39) & 63) == 3 && ((d.returned >> 33) & 63) == 1, "wrong RSP");
            require(written.size() == 4, "RSP before commit");
            d.damage = test == "drop" ? d.returned : uint64_t(1) << 48;
            tick();
            d.damage = 0;
            if (test == "drop") observe_busy(window);
            else {
                for (unsigned i = 0; i < window; ++i) {
                    require(d.link_fault && !d.irq, "parity fault not sticky");
                    tick();
                }
                std::cout << cycle << " sticky fault, no IRQ\n";
            }
            require(written.size() == 4, "replayed write");
            reset();
            require(read(rb_dma_offset(RB_DMA_IN, RB_STATUS)) == 0, "post-reset busy");
            return;
        }
        result(RB_DMA_IN, 16, 0);
        auto tail = test == "early" ? previous : fresh;
        require(written == std::vector<uint32_t>{fresh, tail+1, tail+2, tail+3}, "block contents");
    }
};

int main(int argc, char **argv) {
    std::cout << std::unitbuf;
    if (argc < 2 || argc > 3) return 2;
    Bench b(argc == 3 ? argv[2] : nullptr);
    std::string test(argv[1]);
    const bool diagnose = test.rfind("diagnose_", 0) == 0;
    if (diagnose) {
        test.erase(0, 9);
        // This second observation run must still report each RLAST failure and
        // return nonzero. Allow at most two violations to inspect the outcome.
        b.d.contextp()->errorLimit(3);
    }
    if (test == "read_clean" || test == "read_stale") b.reset_crossing(RB_DMA_IN, test == "read_stale");
    else if (test == "write_clean" || test == "write_stale") b.reset_crossing(RB_DMA_OUT, test == "write_stale");
    else if (test == "global" || test == "local") b.reset_token(test == "local");
    else if (test == "list" || test == "short" || test == "reject_short")
        b.descriptor(test != "list", test == "reject_short");
    else if (test == "reject_early" || test == "reject_missing") b.payload(test.substr(7), true);
    else b.payload(test, false);
    if (diagnose) {
        b.require(b.d.contextp()->errorCount() == (test.find("missing") != std::string::npos ? 2 : 1),
                  "wrong number of violations");
        std::cout << "VIOLATION " << test << " edges=" << b.cycle << '\n';
        return 3;
    }
    std::cout << "PASS " << test << " edges=" << b.cycle << '\n';
}
