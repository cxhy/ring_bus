#include "bus.hpp"
#include <iostream>
#include <string>

using namespace axi4;

static void compare(const std::vector<Access>& got, const std::vector<Access>& want) {
    equal_value(got.size(), want.size(), "access count");
    for (unsigned i = 0; i < want.size(); ++i) {
        equal_value(got[i].addr, want[i].addr, "access address");
        equal_value(got[i].write, want[i].write, "direction");
        equal_value(got[i].data, want[i].data, "access data");
        equal_value(got[i].error, want[i].error, "device error");
    }
}

static Addr address(Burst a, unsigned i) {
    if (a.mode == fixed) return a.addr;
    if (a.mode == incr) return a.addr + 4 * i;
    Addr span = 4 * a.beats;
    return a.addr / span * span + (a.addr + 4 * i) % span;
}

static void round_trip(Bus& b, Burst a, std::mt19937& rng) {
    Words data;
    std::vector<Access> writes, reads;
    for (unsigned i = 0; i < a.beats; ++i) {
        data.push_back(rng());
        writes.push_back({true, address(a, i), data.back(), false});
    }
    b.target.log.clear();
    equal_value(b.write_burst(a, data), okay, "burst BRESP");
    compare(b.target.log, writes);

    for (unsigned i = 0; i < a.beats; ++i) {
        Word word = a.mode == fixed ? data.back() : data[i];
        equal_value(b.target.peek(address(a, i)), word, "target write");
        reads.push_back({false, address(a, i), word, false});
    }
    b.target.log.clear();
    auto results = b.read_burst(a);
    compare(b.target.log, reads);
    for (unsigned i = 0; i < a.beats; ++i) {
        equal_value(results.at(i).resp, okay, "burst RRESP");
        equal_value(results.at(i).data, reads[i].data, "burst RDATA");
    }
}

static void legal(Bus& b, std::mt19937& rng) {
    b.random_stalls = false;
    round_trip(b, {ring(3, 0x1ffffff), 1, incr, id_mask, 2, true}, rng);
    round_trip(b, {ring(3, 1023), 16, fixed, 0}, rng);
    b.random_stalls = true;
    round_trip(b, {ring(3, 0x1ffff00), 256, incr, id_mask}, rng);
    for (unsigned count : {2u, 4u, 8u, 16u}) {
        round_trip(b, {ring(3, 1023), count, wrap, Word(rng()) & id_mask}, rng);
        round_trip(b, {ring(3, 0x1ffffff), count, wrap, id_mask}, rng);
    }
    for (unsigned i = 0; i < 16; ++i) {
        auto mode = Mode(rng() % 3);
        unsigned beats = mode == wrap ? (2u << (rng() % 4)) : 1 + rng() % 16;
        round_trip(b, {ring(3, 0x2000 + rng() % 1000), beats, mode,
                       Word(rng()) & id_mask, 2, bool(i & 1)}, rng);
    }
}

static void errors(Bus& b) {
    const Addr a = ring(3, 0x3000);
    unsigned prior_requests = b.cpu_requests;
    b.target.log.clear();
    for (auto invalid : {Burst{a, 4, reserved}, Burst{a, 17, fixed}, Burst{a, 1, wrap},
                         Burst{a, 3, wrap}, Burst{a, 32, wrap}, Burst{a + 2, 4},
                         Burst{a, 4, incr, 0, 0}, Burst{a, 4, incr, 0, 1},
                         Burst{a, 4, incr, 0, 3}, Burst{a, 4, incr, 0, 7},
                         Burst{a + 4092, 2}, Burst{a + 3076, 256}}) {
        equal_value(b.write_burst(invalid, Words(invalid.beats, 42)), slverr, "bad AW");
        for (auto r : b.read_burst(invalid)) {
            equal_value(r.resp, slverr, "bad AR");
            equal_value(r.data, 0, "invalid RDATA");
        }
    }
    equal_value(b.cpu_requests, prior_requests, "rejected burst on ring");
    for (unsigned node : {0, 4, 5, 35, 63}) {
        Burst bad{ring(node, 0), 3, incr, id_mask};
        equal_value(b.write_burst(bad, {1, 2, 3}), slverr, "bad target B");
        for (auto r : b.read_burst(bad)) {
            equal_value(r.resp, slverr, "bad target R");
            equal_value(r.data, 0, "bad target RDATA");
        }
    }
    check(b.target.log.empty(), "invalid transaction affected target");

    const Words data{11, 12, 13, 14};
    Burst burst{a, 4, incr, id_mask};
    equal_value(b.write_burst(burst, data, {0, 0, 0, 0}), okay, "null burst");
    check(b.target.log.empty(), "null burst on target");
    for (unsigned mask = 1; mask < 15; ++mask) {
        b.target.log.clear();
        equal_value(b.write_burst(burst, data, {15, mask, 15, 15}), slverr, "partial strobe");
        compare(b.target.log, {{true, a, 11, false}});
    }
    b.target.log.clear();
    equal_value(b.write_burst(burst, data, {0, 15, 0, 15}), okay, "no-op strobe");
    compare(b.target.log, {{true, a+4, 12, false}, {true, a+12, 14, false}});

    for (int toggle : {0, 1, 3}) {
        b.target.log.clear();
        equal_value(b.write_burst(burst, data, {}, toggle), slverr, "bad WLAST");
        std::vector<Access> expected;
        for (int i = 0; i < toggle; ++i) expected.push_back({true, a+4*i, data[i], false});
        compare(b.target.log, expected);
    }
    for (bool device_error : {false, true}) {
        auto& fault = device_error ? b.fail : b.deny;
        fault = a+4;
        for (unsigned i = 0; i < 4; ++i) b.target.poke(a+4*i, 100+i);
        b.target.log.clear();
        equal_value(b.write_burst(burst, data), slverr, "target error B");
        std::vector<Access> expected{{true, a, 11, false}};
        if (device_error) expected.push_back({true, a+4, 12, true});
        compare(b.target.log, expected);
        b.target.log.clear();
        auto result = b.read_burst(burst);
        expected = {{false, a, 11, false}};
        if (device_error) expected.push_back({false, a+4, 101, true});
        expected.push_back({false, a+8, 102, false});
        expected.push_back({false, a+12, 103, false});
        compare(b.target.log, expected);
        Words values{11, 0, 102, 103};
        for (unsigned i = 0; i < 4; ++i) {
            equal_value(result[i].resp, i == 1 ? slverr : okay, "per-beat RRESP");
            equal_value(result[i].data, values[i], "per-beat RDATA");
        }
        fault = ~Addr(0);
    }
}

static void stalls(Bus& b) {
    const Addr a = ring(3, 0x5000);
    b.target.log.clear();
    b.hold_aw = true;
    b.start_write({a, 2, incr, id_mask}, {10, 20});
    b.until([&]{ return b.sent == 1; }, "W before AW blocked", 100);
    equal_value(b.read_reg(a), 0, "read while AW pending");
    compare(b.target.log, {{false, a, 0, false}});

    b.hold_aw = false;
    b.hold_b = true;
    b.until([&]{ return b.d.s_axi_bvalid; }, "B blocked by BREADY");
    equal_value(b.read_reg(a+4), 20, "read while B stalled");
    b.hold_b = false;
    b.until([&]{ return !b.writing; }, "B timeout");
    equal_value(b.bresp, okay, "W before AW BRESP");

    b.hold_w = true;
    b.start_write({a+8}, {30});
    b.until([&]{ return b.aw_done; }, "AW before W blocked", 100);
    b.hold_r = true;
    b.start_read({a, 2, incr, id_mask});
    b.until([&]{ return b.d.s_axi_rvalid; }, "read blocked by missing W/RREADY");
    b.hold_w = false;
    b.until([&]{ return !b.writing; }, "write blocked by stalled R");
    equal_value(b.bresp, okay, "AW before W BRESP");
    compare(b.target.log, {{false, a, 0, false}, {true, a, 10, false},
                           {true, a+4, 20, false}, {false, a+4, 20, false},
                           {false, a, 10, false}, {true, a+8, 30, false}});
    b.hold_r = false;
    b.until([&]{ return !b.reading; }, "R timeout");
    equal_value(b.replies.at(0).data, 10, "first stalled R");
    equal_value(b.replies.at(1).data, 20, "second R");

    b.random_stalls = false;
    b.start_write({a+16, 4, incr, id_mask}, {40, 41, 42, 43});
    b.start_read({a, 3});
    b.tick();
    check(b.aw_done && b.sent == 1 && !b.d.s_axi_arvalid, "independent AW/W/AR");
    b.until([&]{ return !b.reading && !b.writing; }, "simultaneous transfer");
    equal_value(b.bresp, okay, "concurrent BRESP");
    for (unsigned i = 0; i < 3; ++i) {
        equal_value(b.replies.at(i).resp, okay, "concurrent RRESP");
        equal_value(b.replies.at(i).data, 10*(i+1), "concurrent RDATA");
    }
    for (unsigned i = 0; i < 4; ++i)
        equal_value(b.target.peek(a+16+4*i), 40+i, "concurrent write");
    b.random_stalls = true;
}

static void cancellation(Bus& b) {
    const Addr a = ring(3, 0x6000);
    b.target.log.clear();
    b.hold_target = true;
    b.start_write({a, 4}, {11, 12, 13, 14});
    b.until([&]{ return b.d.mem_wr; }, "no pending device request");
    for (unsigned i = 0; i < 20; ++i) b.tick();
    b.reset();
    b.hold_aw = true;
    b.start_write({a}, {2});
    b.until([&]{ return b.sent; }, "no buffered W");
    b.reset();
    check(b.target.log.empty(), "canceled write escaped");
    b.hold_r = b.hold_b = true;
    b.start_write({a}, {3});
    b.start_read({a+4, 2});
    b.until([&]{ return b.d.s_axi_rvalid && b.d.s_axi_bvalid; }, "pending B and R");
    b.d.s_axi_awvalid = b.d.s_axi_arvalid = b.d.s_axi_wvalid = 1;
    for (unsigned i = 0; i < 8; ++i) {
        b.tick();
        check(b.d.s_axi_awvalid && b.d.s_axi_arvalid && b.d.s_axi_wvalid,
              "accepted a second transaction while response pending");
    }
    b.reset();
    for (unsigned i = 0; i < 64; ++i) b.tick();
    equal_value(b.target.log.size(), 2, "reset canceled pending beat");
    equal_value(b.read_reg(a), 3, "reset retained prior write");
    b.write_reg(a, 4);
    equal_value(b.read_reg(a), 4, "post-reset write");
}

static std::vector<Access> select(const Memory& mem, bool write) {
    std::vector<Access> result;
    for (auto op : mem.log) if (op.write == write) result.push_back(op);
    return result;
}

static void dma(Bus& b, std::mt19937& rng) {
    constexpr unsigned n = 39;
    constexpr Addr src = 0x100000ff8, dst = 0x220000ffc;
    constexpr Word in = 0x7ffb, out = 0x8ffe;
    std::vector<Access> reads, writes, in_ddr, out_ddr;
    b.target.log.clear();
    b.ddr.log.clear();
    for (unsigned i = 0; i < n; ++i) {
        Word x = rng(), y = rng();
        b.ddr.poke(src + 4*i, x);
        b.target.poke(ring(3, out+i), y);
        reads.push_back({false, ring(3, out+i), y, false});
        writes.push_back({true, ring(3, in+i), x, false});
        in_ddr.push_back({false, src + 4*i, x, false});
        out_ddr.push_back({true, dst + 4*i, y, false});
    }
    rb_dma_desc load{}, save{};
    check(rb_dma_prepare(&load, 5, 3, in, src, n*4), "prepare IN");
    check(rb_dma_prepare(&save, 5, 3, out, dst, n*4), "prepare OUT");
    const Addr csr = rb_dma_offset(RB_DMA_IN, RB_DDR_LO);
    equal_value(b.write_burst({csr, 2}, {55, 66}), okay, "CSR write burst");
    equal_value(b.write_burst({csr-4, 3}, {1, 2, 3}), slverr, "read-only CSR");
    equal_value(b.read_reg(csr), 55, "CSR suppression low");
    equal_value(b.read_reg(csr+4), 66, "CSR suppression high");
    b.hold_ddr = true;
    for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
        b.write_reg(rb_dma_offset(ch, RB_IRQ_EN), 1);
        check(rb_dma_direct(Bus::store, &b, ch, ch == RB_DMA_IN ? &load : &save),
              "start direct DMA");
    }
    for (auto ch : {RB_DMA_IN, RB_DMA_OUT})
        equal_value(b.read_reg(rb_dma_offset(ch, RB_STATUS)), RB_BUSY, "DMA active");
    b.hold_ddr = false;
    auto config = b.read_burst({rb_dma_offset(RB_DMA_IN, RB_DDR_LO), 5, incr, id_mask});
    Words wanted{load.ddr_lo, load.ddr_hi, 3, in, n*4};
    for (unsigned i = 0; i < wanted.size(); ++i) {
        equal_value(config.at(i).resp, okay, "DMA CSR read");
        equal_value(config.at(i).data, wanted[i], "DMA CSR contents");
    }
    b.until([&]{ return b.d.irq == 3; }, "DMA IRQ");
    compare(select(b.target, false), reads);
    compare(select(b.target, true), writes);
    compare(select(b.ddr, false), in_ddr);
    compare(select(b.ddr, true), out_ddr);
    for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
        equal_value(b.read_reg(rb_dma_offset(ch, RB_STATUS)), RB_DONE, "DMA status");
        equal_value(b.read_reg(rb_dma_offset(ch, RB_PROGRESS)), n*4, "DMA progress");
        b.write_reg(rb_dma_offset(ch, RB_IRQ_STATUS), 1);
    }
    equal_value(b.d.irq, 0, "IRQ clear");

    constexpr Addr table = 0x311000000;
    b.ddr.poke(table, load.ddr_lo);
    b.ddr.poke(table+4, load.ddr_hi);
    b.ddr.poke(table+8, load.target);
    b.ddr.poke(table+12, load.length_bytes);
    b.target.log.clear();
    check(rb_dma_list(Bus::store, &b, RB_DMA_IN, table, 1), "list mode");
    b.until([&]{ return b.d.irq == 1; }, "list IRQ");
    equal_value(b.read_reg(rb_dma_offset(RB_DMA_IN, RB_STATUS)), RB_DONE, "list status");
    compare(b.target.log, writes);
    for (unsigned i = 0; i < n; ++i) {
        equal_value(b.ddr.peek(dst + 4*i), out_ddr[i].data, "DMA OUT image");
        equal_value(b.target.peek(ring(3, in+i)), writes[i].data, "DMA IN image");
    }
}

static void ddr_id_errors(Bus& b) {
    for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
        b.reset();
        b.target.log.clear();
        b.ddr.log.clear();
        b.d.m0_axi_rid = ch == RB_DMA_IN;
        b.d.m1_axi_bid = ch == RB_DMA_OUT;
        rb_dma_desc task{};
        check(rb_dma_prepare(&task, 5, 3, 0x9000, 0x10000, 64), "prepare ID error");
        b.write_reg(rb_dma_offset(ch, RB_IRQ_EN), 1);
        check(rb_dma_direct(Bus::store, &b, ch, &task), "start ID error");
        b.until([&]{ return b.d.irq != 0; }, "ID error IRQ");
        equal_value(b.read_reg(rb_dma_offset(ch, RB_STATUS)), RB_ERROR, "ID status");
        equal_value(b.read_reg(rb_dma_offset(ch, RB_ERR_CODE)), 3, "ID error code");
        equal_value(b.read_reg(rb_dma_offset(ch, RB_PROGRESS)), 0, "ID progress");
        equal_value(b.target.log.size(), ch == RB_DMA_IN ? 0 : 8, "ID target accesses");
        equal_value(b.ddr.log.size(), 8, "ID failed block");
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    unsigned seed = argc > 1 ? std::stoul(argv[1]) : 301;
    std::mt19937 rng(seed);
    Bus b(seed ^ 0x5811);
    const char *scenario = "legal";
    try {
        legal(b, rng);
        scenario = "errors";
        errors(b);
        scenario = "stalls";
        stalls(b);
        scenario = "reset";
        cancellation(b);
        scenario = "dma";
        dma(b, rng);
        scenario = "DDR ID errors";
        ddr_id_errors(b);
        for (unsigned i = 0; i < 64; ++i) b.tick();
    } catch (const std::exception& ex) {
        std::cerr << "FAIL seed=" << seed << " case=" << scenario
                  << " cycle=" << b.cycles << " " << ex.what() << '\n';
        return 1;
    }
    std::cout << "PASS axi4 ID_WIDTH=" << AXI_ID_WIDTH << " seed=" << seed
              << " cycles=" << b.cycles << " cpu_requests=" << b.cpu_requests << '\n';
}
