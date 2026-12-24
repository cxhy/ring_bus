#include "Vaxi4_ring_slave.h"
#include <cstdint>
#include <iostream>
#include <random>
#include <stdexcept>

namespace {
using Addr = uint64_t;
using Slave = Vaxi4_ring_slave;
constexpr Addr last_word = (1ull << 33) - 4;
unsigned cycles, aw_first, w_first;
std::mt19937 rng(21);

void check(bool ok, const char* what) {
    if (!ok) throw std::runtime_error(what);
}

void edge(Slave& d) {
    d.clk = 0;
    d.eval();
    d.clk = 1;
    d.eval();
    ++cycles;
}

void reset(Slave& d) {
    d.rst_n = 0;
    d.s_axi_awvalid = d.s_axi_wvalid = d.s_axi_arvalid = 0;
    d.s_axi_bready = d.s_axi_rready = 0;
    d.lite_arready = d.lite_awready = d.lite_wready = 0;
    d.lite_bvalid = d.lite_rvalid = 0;
    edge(d);
    check(!d.lite_arvalid && !d.lite_awvalid && !d.lite_wvalid &&
          !d.s_axi_rvalid && !d.s_axi_bvalid, "valid after reset");
    d.rst_n = 1;
}

void pair_test(Slave& d, unsigned kind, unsigned n, Addr base) {
    d.s_axi_awaddr = d.s_axi_araddr = base;
    d.s_axi_awsize = d.s_axi_arsize = 2;
    d.s_axi_awlen = d.s_axi_arlen = n - 1;
    d.s_axi_awburst = d.s_axi_arburst = kind;
    d.s_axi_awid = 0xcdef;
    d.s_axi_arid = 0x9234;
    d.s_axi_arvalid = d.s_axi_awvalid = d.s_axi_wvalid = 1;
    d.s_axi_wstrb = 15;
    d.s_axi_wlast = n == 1;
    d.s_axi_wdata = 1;
    const bool legal = base % 4 == 0 &&
        ((kind == 0 && n <= 16) || (kind == 1 && base % 4096 + 4*n <= 4096) ||
         (kind == 2 && n >= 2 && n <= 16 && !(n & (n-1))));
    auto addr = [&](unsigned i) -> Addr {
        if (kind == 0) return base;
        if (kind == 1) return base + 4*i;
        return base / (4*n) * (4*n) + (base + 4*i) % (4*n);
    };

    unsigned writes = 0, reads = 0, sent = 0;
    bool have_aw = false, have_w = false, have_ar = false, have_r = false, done = false;
    bool stall_aw = false, stall_w = false, stall_ar = false, stall_b = false, stall_r = false;
    unsigned deadline = cycles + 40000;
    while (!done || reads != n) {
        check(cycles < deadline, "timeout");
        d.lite_awready = cycles % 13 == 0;
        d.lite_wready = cycles % 11 == 0;
        d.lite_arready = cycles % 7 == 0;
        d.s_axi_rready = rng() % 9 == 0;
        d.s_axi_bready = rng() % 5 == 0;
        const bool read_error = reads % 11 == 8;
        d.lite_rresp = read_error ? 2 : 0;
        d.lite_bresp = 0;
        d.lite_rdata = 0x10000 + reads;
        d.lite_rvalid = have_ar && !have_r;
        d.lite_bvalid = have_aw && have_w;
        d.clk = 0;
        d.eval();

        check((!stall_aw || d.lite_awvalid) && (!stall_w || d.lite_wvalid) &&
              (!stall_ar || d.lite_arvalid) && (!stall_b || d.s_axi_bvalid) &&
              (!stall_r || d.s_axi_rvalid), "VALID dropped");
        if (d.lite_awvalid)
            check(legal && !have_aw && writes < sent && d.lite_awaddr == addr(writes), "AW");
        if (d.lite_wvalid)
            check(legal && !have_w && writes < sent && d.lite_wstrb == 15 &&
                  d.lite_wdata == writes+1, "W");
        if (d.lite_arvalid)
            check(legal && !have_ar && reads < n && d.lite_araddr == addr(reads), "AR");
        if (d.s_axi_rvalid) {
            check(reads < n && d.s_axi_rid == 0x9234 && d.s_axi_rlast == (reads+1 == n), "RID/LAST");
            check(!legal || have_r, "early read response");
            check(d.s_axi_rresp == (!legal || read_error ? 2 : 0), "RRESP");
            check(d.s_axi_rdata == (!legal || read_error ? 0 : 0x10000 + reads), "RDATA");
        }
        if (d.s_axi_bvalid)
            check(!done && d.s_axi_bid == 0xcdef && d.s_axi_bresp == (legal ? 0 : 2) &&
                  sent == n && writes == (legal ? n : 0), "B count/ID/response");

        stall_aw = d.lite_awvalid && !d.lite_awready;
        stall_w = d.lite_wvalid && !d.lite_wready;
        stall_ar = d.lite_arvalid && !d.lite_arready;
        stall_r = d.s_axi_rvalid && !d.s_axi_rready;
        stall_b = d.s_axi_bvalid && !d.s_axi_bready;
        if (d.lite_bvalid && d.lite_bready) {
            ++writes;
            have_aw = have_w = false;
        }
        if (d.lite_awvalid && d.lite_awready) have_aw = true;
        if (d.lite_wvalid && d.lite_wready) have_w = true;
        aw_first += have_aw && !have_w;
        w_first += have_w && !have_aw;
        if (d.lite_arvalid && d.lite_arready) have_ar = true;
        if (d.lite_rvalid && d.lite_rready) have_r = true;
        if (d.s_axi_bvalid && d.s_axi_bready) done = true;
        if (d.s_axi_rvalid && d.s_axi_rready) {
            ++reads;
            have_ar = have_r = false;
        }
        bool w = d.s_axi_wready && d.s_axi_wvalid;
        bool aw = d.s_axi_awready && d.s_axi_awvalid;
        bool ar = d.s_axi_arready && d.s_axi_arvalid;
        edge(d);
        if (w) {
            ++sent;
            d.s_axi_wdata = sent+1;
            d.s_axi_wlast = sent+1 == n;
            d.s_axi_wvalid = sent < n;
        }
        if (aw) d.s_axi_awvalid = 0;
        if (ar) d.s_axi_arvalid = 0;
    }
}

void reset_half_write(Slave& d, bool address_first) {
    reset(d);
    d.s_axi_awaddr = last_word;
    d.s_axi_awsize = 2;
    d.s_axi_awlen = 0;
    d.s_axi_awburst = 1;
    d.s_axi_wstrb = 15;
    d.s_axi_wlast = 1;
    d.s_axi_awvalid = d.s_axi_wvalid = 1;
    edge(d);
    d.s_axi_awvalid = d.s_axi_wvalid = 0;
    for (unsigned i = 0; i < 20 && !(d.lite_awvalid && d.lite_wvalid); ++i) edge(d);
    check(d.lite_awvalid && d.lite_wvalid, "Lite did not issue both halves");
    d.lite_awready = address_first;
    d.lite_wready = !address_first;
    edge(d);
    check(d.lite_awvalid == !address_first && d.lite_wvalid == address_first, "half accepted");
    reset(d);
    d.lite_awready = d.lite_wready = 1;
    for (int i = 0; i < 4; ++i) {
        edge(d);
        check(!d.lite_awvalid && !d.lite_wvalid && !d.s_axi_bvalid, "write after reset");
    }
}
}

int main() {
    Slave d;
    reset(d);
    unsigned pairs = 0;
    try {
        for (unsigned kind = 0; kind < 4; ++kind)
            for (unsigned n = 1; n <= 256; ++n)
                for (Addr a : {last_word, last_word-1020, last_word-1016, last_word-4092, last_word-3}) {
                    pair_test(d, kind, n, a);
                    ++pairs;
                }
        check(aw_first && w_first, "both Lite arrival orders required");
        reset_half_write(d, false);
        reset_half_write(d, true);
    } catch (const std::exception& e) {
        std::cerr << "FAIL completed=" << pairs << " cycle=" << cycles << " " << e.what() << '\n';
        return 1;
    }
    d.final();
    std::cout << "PASS AXI4 standalone pairs=" << pairs << ", AW/W stalls and half-write reset\n";
}
