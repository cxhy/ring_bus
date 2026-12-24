#include "Vring_dma_route.h"
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>

static Vring_dma_route dut;
static unsigned cases, cycle;
constexpr uint64_t m0 = 0x100001000ULL, m1 = 0x200002000ULL;

static void check(bool ok, const char *label) {
    if (!ok) {
        std::fprintf(stderr, "FAIL case=%u cycle=%u %s\n", cases, cycle, label);
        std::exit(1);
    }
}

static void tick() {
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.eval();
}

struct Burst {
    uint64_t addr;
    unsigned beats;
    bool allowed;
};

static void pair(Burst r, Burst w, unsigned order) {
    ++cases;
    dut.araddr = r.addr;
    dut.awaddr = w.addr;
    dut.arlen = r.beats - 1;
    dut.awlen = w.beats - 1;
    bool ar = false, aw = false;
    unsigned nr = 0, nw = 0, held_b = 0;
    bool done_b = false;
    for (cycle = 0; cycle < 80; ++cycle) {
        dut.arvalid = !ar;
        dut.awvalid = !aw && (order != 1 || cycle >= 3);
        dut.wvalid = nw < w.beats && (order != 2 || cycle >= 4);
        dut.wlast = nw + 1 == w.beats;
        dut.d_arready = cycle >= 2;
        dut.d_awready = order != 1 || cycle >= 12;
        dut.d_wready = cycle % 3 != 1;
        dut.d_rvalid = r.allowed && ar && nr < r.beats;
        dut.d_rdata = 0x12340000 + nr;
        dut.d_rresp = nr % 2 ? 2 : 0;
        dut.d_rlast = nr + 1 == r.beats;
        dut.rready = cycle % 4 == 3;
        bool response = aw && nw == w.beats && !done_b;
        dut.d_bvalid = w.allowed && response;
        dut.d_bresp = 2;
        dut.bready = held_b >= 3;
        dut.eval();

        check(dut.d_arvalid == (r.allowed && dut.arvalid), "AR route");
        check(dut.d_awvalid == (w.allowed && dut.awvalid), "AW route");
        check(dut.d_wvalid == (w.allowed && dut.wvalid && (aw || dut.awvalid)), "W route");
        check(dut.rvalid == (ar && nr < r.beats), "R count");
        if (dut.rvalid) {
            check(r.allowed || !dut.d_rready, "local R consumed DDR R");
            check(dut.rdata == (r.allowed ? dut.d_rdata : 0), "RDATA");
            check(dut.rresp == (r.allowed ? dut.d_rresp : 3), "RRESP");
            check(dut.rlast == (nr + 1 == r.beats), "RLAST");
        }
        check(dut.bvalid == response, "B timing");
        check(!response || w.allowed || !dut.d_bready, "local B consumed DDR B");
        if (response) check(dut.bresp == (w.allowed ? 2 : 3), "BRESP");

        bool take_ar = dut.arvalid && dut.arready;
        bool take_aw = dut.awvalid && dut.awready;
        bool take_w = dut.wvalid && dut.wready;
        bool take_r = dut.rvalid && dut.rready;
        bool take_b = dut.bvalid && dut.bready;
        check((dut.d_arvalid && dut.d_arready) == (take_ar && r.allowed), "AR lost");
        check((dut.d_awvalid && dut.d_awready) == (take_aw && w.allowed), "AW lost");
        check((dut.d_wvalid && dut.d_wready) == (take_w && w.allowed), "W lost");
        check((dut.d_rvalid && dut.d_rready) == (take_r && r.allowed), "R lost");
        check((dut.d_bvalid && dut.d_bready) == (take_b && w.allowed), "B lost");
        check(!take_w || aw || dut.awvalid, "accepted W without route");
        if (done_b && nr == r.beats) return;
        tick();
        ar |= take_ar;
        aw |= take_aw;
        nr += take_r;
        nw += take_w;
        held_b += response && !take_b;
        done_b |= take_b;
        if (ar) dut.araddr = r.allowed ? 0 : m0 + 4;
        if (aw) dut.awaddr = w.allowed ? 0 : m1 + 4;
    }
    check(false, "timeout");
}

static std::array<Burst, 6> probes(uint64_t base, unsigned beats) {
    const auto last_start = base + 0x88 - 4 * beats;
    return {{{base, beats, false}, {base + 4, beats, true},
             {uint32_t(base + 4), beats, false}, {last_start, beats, true},
             {last_start + 4, beats, false}, {UINT64_MAX - 3, beats, false}}};
}

int main() {
    dut.rst_n = 0;
    tick();
    dut.rst_n = 1;
    dut.arvalid = dut.awvalid = dut.wvalid = 1;
    dut.araddr = dut.awaddr = 0;
    dut.arlen = dut.awlen = 7;
    dut.wlast = dut.rready = dut.bready = 0;
    dut.eval();
    check(dut.arready && dut.awready && dut.wready, "setup refused");
    tick();
    check(dut.rvalid && !dut.rlast && !dut.bvalid, "expected active rejection");
    dut.rst_n = dut.arvalid = dut.awvalid = dut.wvalid = 0;
    tick();
    dut.rst_n = 1;
    dut.eval();
    check(!dut.rvalid && !dut.bvalid, "stale reply after reset");
    for (unsigned nr = 1; nr <= 8; ++nr)
        for (unsigned nw = 1; nw <= 8; ++nw)
            for (auto r : probes(m0, nr))
                for (auto w : probes(m1, nw))
                    for (unsigned order = 0; order < 3; ++order) pair(r, w, order);
    dut.final();
    std::printf("PASS %u simultaneous read/write pairs, 1..8 beats, bounds, overflow, stalls\n", cases);
}
