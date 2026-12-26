#include "bus.hpp"
#include <iostream>
#include <string>

using namespace axi4;

struct Map {
    Word slot, bytes;
    Addr base() const { return 3 * slot; }
    bool paged() const { return bytes > slot; }
    Word half() const { return slot / 2; }
    Word last_page() const { return bytes / half() - 1; }
};

constexpr Addr sel3 = 3 * 4, sel4 = 4 * 4;

// Bus labels target accesses with ring(3, physical word), independent of CPU mapping.
static void round_trip(Bus& b, Addr cpu, Word offset) {
    Word value = 0xaced0000 ^ offset;
    b.target.log.clear();
    b.write_reg(cpu, value);
    equal_value(b.read_reg(cpu), value, "CPU readback");
    equal_value(b.target.log.size(), 2, "CPU access count");
    for (unsigned i = 0; i < 2; ++i) {
        auto access = b.target.log[i];
        equal_value(access.addr, ring(3, offset / 4), "physical address");
        equal_value(access.write, i == 0, "CPU direction");
        equal_value(access.data, value, "CPU payload");
    }
}

static void reject(Bus& b, Burst burst) {
    auto requests = b.cpu_requests;
    b.target.log.clear();
    equal_value(b.write_burst(burst, Words(burst.beats, 2)), slverr, "invalid BRESP");
    for (auto r : b.read_burst(burst)) {
        equal_value(r.resp, slverr, "invalid RRESP");
        equal_value(r.data, 0, "invalid RDATA");
    }
    equal_value(b.cpu_requests, requests, "rejected CPU request on ring");
    check(b.target.log.empty(), "invalid access affected target");
}

static void selectors(Bus& b, Map m) {
    auto requests = b.cpu_requests;
    equal_value(b.read_reg(sel3), 1, "initial page");
    equal_value(b.read_reg(sel4), 1, "independent initial page");
    equal_value(b.write_burst({sel3, 2}, {3, 2}), okay, "successive selectors");
    auto replies = b.read_burst({sel3 - 4, 3});
    equal_value(replies[0].resp, slverr, "invalid first selector");
    equal_value(replies[0].data, 0, "invalid selector data");
    for (unsigned i : {1, 2}) {
        equal_value(replies[i].resp, okay, "read after bad selector");
        equal_value(replies[i].data, 4 - i, "selector data");
    }

    reject(b, {sel3 + 256});
    for (Word page : {0u, m.last_page() + 1, 0x80000003u, 0xffffffffu})
        equal_value(b.write_burst({sel3}, {page}), slverr, "illegal page");
    equal_value(b.write_burst({sel3}, {2}, {0}), okay, "zero strobe");
    equal_value(b.write_burst({sel3}, {2}, {1}), slverr, "partial strobe");
    equal_value(b.read_reg(sel3), 3, "selector changed after rejected write");
    equal_value(b.write_burst({sel3, 3, fixed}, {4, 0, 5}), slverr, "error drain");
    equal_value(b.read_reg(sel3), 4, "selector write prefix");
    equal_value(b.read_reg(sel4), 2, "other selector changed");
    equal_value(b.cpu_requests, requests, "selector access on ring");

    b.write_reg(sel3, m.last_page());
    equal_value(b.read_reg(sel3), m.last_page(), "last page readback");
    round_trip(b, m.base() + m.half() - 4, m.half() - 4);
    round_trip(b, m.base() + m.half(), m.bytes - m.half());
    reject(b, {m.base() + m.half() - 4, 2}); // crosses 4 KiB
}

static void bursts(Bus& b, Map m) {
    // Start WRAP at the last word. Check the entire physical sequence.
    Addr end = m.base() + (m.paged() ? m.slot : m.bytes);
    Words payload{11, 22, 33, 44};
    b.hold_aw = b.hold_b = true;
    b.target.log.clear();
    b.start_write({end - 4, 4, wrap, id_mask}, payload);
    b.until([&]{ return b.sent == 1; }, "W before AW");
    if (m.paged()) equal_value(b.read_reg(sel3), m.last_page(), "read with W held");
    check(!b.aw_done && b.target.log.empty(), "early write before AW");
    b.hold_aw = false;
    b.until([&]{ return b.d.s_axi_bvalid; }, "waiting for B");
    auto data = b.read_burst({end - 16, 4, incr, id_mask});
    b.hold_b = false;
    b.until([&]{ return !b.writing; }, "B handshake");
    equal_value(b.bresp, okay, "WRAP BRESP");
    equal_value(b.target.log.size(), 8, "burst accesses");
    Word word = m.bytes / 4 - 4;
    for (unsigned i = 0; i < 4; ++i) {
        equal_value(data[i].resp, okay, "INCR RRESP");
        equal_value(data[i].data, payload[(i + 1) % 4], "INCR RDATA");
        equal_value(b.target.log[i].addr, ring(3, word + (i + 3) % 4), "WRAP address");
        equal_value(b.target.log[i + 4].addr, ring(3, word + i), "INCR address");
    }
}

static void snapshot(Bus& b, Map m) {
    Addr window = m.base() + m.half();
    b.write_reg(sel3, 1);
    equal_value(b.write_burst({window, 2}, {10, 11}), okay, "write page 1");
    b.write_reg(sel3, 2);
    equal_value(b.write_burst({window, 2}, {20, 21}), okay, "write page 2");
    b.target.log.clear();
    b.hold_r = true;
    b.start_read({window, 2, incr, id_mask});
    b.until([&]{ return b.d.s_axi_rvalid; }, "first R beat");
    b.write_reg(sel3, 1);
    equal_value(b.target.log.size(), 1, "read ahead under R stall");
    b.hold_r = false;
    b.until([&]{ return !b.reading; }, "read after page switch");
    for (unsigned i : {0, 1}) {
        equal_value(b.replies[i].resp, okay, "snapshot RRESP");
        equal_value(b.replies[i].data, 20 + i, "snapshot RDATA");
        equal_value(b.target.log.at(i).addr, ring(3, m.slot / 4 + i), "snapshot address");
    }
    equal_value(b.read_reg(window), 10, "new AR after page switch");

    b.hold_aw = true;
    b.start_write({sel3}, {3});
    b.until([&]{ return b.sent == 1; }, "buffer page W");
    equal_value(b.read_reg(sel3), 1, "W without AW changed page");
    b.reset();
    equal_value(b.read_reg(sel3), 1, "cancelled W survived reset");

    // With no stalls a local write executes one edge after AW and W.
    b.random_stalls = false;
    b.start_write({sel3}, {2});
    b.tick();
    check(b.aw_done && b.sent == 1, "expected AW and W handshake");
    b.start_read({window});
    b.tick();
    check(!b.d.s_axi_arvalid && b.d.s_axi_bvalid, "AR on selector update edge");
    b.until([&]{ return !b.reading && !b.writing; }, "simultaneous AR and page update");
    equal_value(b.bresp, okay, "concurrent BRESP");
    equal_value(b.replies.at(0).resp, okay, "concurrent RRESP");
    equal_value(b.replies.at(0).data, 10, "AR must use old page on update edge");
    equal_value(b.read_reg(window), 20, "AR following update");
    b.random_stalls = true;

    b.hold_b = b.hold_r = true;
    b.start_write({sel3}, {3});
    b.until([&]{ return b.d.s_axi_bvalid; }, "page B");
    b.start_read({window, 2});
    b.until([&]{ return b.d.s_axi_rvalid; }, "R while B stalled");
    b.reset();
    equal_value(b.read_reg(sel3), 1, "selector reset");
    equal_value(b.read_reg(sel4), 1, "other selector reset");
    equal_value(b.read_reg(window), 10, "reset page data");
    b.write_reg(sel3, 2);
    equal_value(b.read_reg(window), 20, "committed data after reset");
}

static void task(Bus& b, Map m, rb_dma_channel ch, bool list,
                 Word word, Word length, Word error, Word node = 3) {
    const Addr csr = ch * m.slot;
    const Addr payload = (Addr(ch) << 32) + 0xff8;
    constexpr Addr table = 0x300000000;
    b.ddr.log.clear();
    b.target.log.clear();
    b.write_reg(csr + RB_IRQ_EN, 1);
    if (list) {
        b.ddr.poke(table, Word(payload));
        b.ddr.poke(table + 4, payload >> 32);
        b.ddr.poke(table + 8, (node << 25) | word);
        b.ddr.poke(table + 12, length);
        b.write_reg(csr + RB_DESC_LO, Word(table));
        b.write_reg(csr + RB_DESC_HI, table >> 32);
        b.write_reg(csr + RB_DESC_COUNT, 1);
    } else {
        b.write_reg(csr + RB_DDR_LO, Word(payload));
        b.write_reg(csr + RB_DDR_HI, payload >> 32);
        b.write_reg(csr + RB_NODE, node);
        b.write_reg(csr + RB_RING_WORD, word);
        b.write_reg(csr + RB_LENGTH_BYTES, length);
    }
    b.write_reg(csr + RB_CTRL, list ? RB_LIST : RB_DIRECT);
    b.until([&]{ return b.d.irq == (1u << (ch - 1)); }, "DMA IRQ timeout");
    equal_value(b.read_reg(csr + RB_STATUS), error ? RB_ERROR : RB_DONE, "DMA status");
    equal_value(b.read_reg(csr + RB_ERR_CODE), error, "DMA error code");
    equal_value(b.read_reg(csr + RB_PROGRESS), error ? 0 : length, "DMA progress");
    b.write_reg(csr + RB_IRQ_STATUS, 1);

    unsigned beats = error ? 0 : length / 4;
    unsigned fetch = list ? 4 : 0;
    equal_value(b.target.log.size(), beats, "DMA target count");
    equal_value(b.ddr.log.size(), fetch + beats, "DDR count");
    for (unsigned i = 0; i < fetch; ++i) {
        check(!b.ddr.log[i].write, "descriptor direction");
        equal_value(b.ddr.log[i].addr, table + 4*i, "descriptor address");
    }
    for (unsigned i = 0; i < beats; ++i) {
        auto dev = b.target.log[i];
        auto ddr = b.ddr.log[fetch + i];
        equal_value(dev.addr, ring(3, word + i), "DMA physical word");
        equal_value(dev.write, ch == RB_DMA_IN, "DMA direction");
        equal_value(ddr.addr, payload + 4*i, "DDR payload address");
        equal_value(ddr.write, ch == RB_DMA_OUT, "DDR direction");
        equal_value(dev.data, ddr.data, "DMA payload");
    }
    if (error) {
        equal_value(b.read_reg(csr + RB_ERR_RING_WORD), word, "failed word");
        equal_value(b.read_reg(csr + RB_ERR_DDR_LO), Word(payload), "failed DDR low");
        equal_value(b.read_reg(csr + RB_ERR_DDR_HI), payload >> 32, "failed DDR high");
    }
}

static void dma(Bus& b, Map m) {
    Word limit = m.bytes / 4;
    for (bool list : {false, true}) {
        for (auto ch : {RB_DMA_IN, RB_DMA_OUT}) {
            task(b, m, ch, list, limit - 1, 8, 1);
            task(b, m, ch, list, limit - 1, 0xfffffffcu, 1);
            if (limit < (1u << 25)) task(b, m, ch, list, limit, 4, 1);
        }
        // Slot 4 is absent on the ring. A missing target is a runtime address fault.
        task(b, m, RB_DMA_OUT, list, 4096, 4, 6, 4);
        Word first = list ? 0xdd000000 : 0xaa000000;
        for (unsigned i = 0; i < 4; ++i) b.ddr.poke(0x100000ff8 + 4*i, first + i);
        task(b, m, RB_DMA_IN, list, limit - 4, 16, 0);
        task(b, m, RB_DMA_OUT, list, limit - 4, 16, 0);
        for (unsigned i = 0; i < 4; ++i)
            equal_value(b.ddr.peek(0x200000ff8 + 4*i), first + i, "DMA copy");
        if (m.paged()) {
            equal_value(b.read_reg(sel3), 2, "DMA changed CPU selector");
            b.write_reg(sel3, m.last_page());
            equal_value(b.read_reg(m.base() + m.slot - 4), first + 3, "CPU view of DMA");
            b.write_reg(sel3, 2);
        }
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc != 3) return 2;
    std::string mode = argv[1];
    constexpr Word KiB = 1024, MiB = 1024 * KiB;
    Map m = mode == "DIRECT" ? Map{128 * KiB, 64 * KiB} :
            mode == "PAGED" ? Map{128 * KiB, 4 * MiB} : Map{32 * KiB, 128 * MiB};
    Bus b(std::stoul(argv[2]));
    const char *scenario = "CPU";
    try {
        round_trip(b, m.base(), 0);
        reject(b, {63 * m.slot, 2});
        reject(b, {m.slot + 0x48});
        if (m.paged()) {
            selectors(b, m);
        } else {
            reject(b, {sel3});
            reject(b, {m.base() + m.bytes});
            reject(b, {m.base() + m.bytes, 4});
            reject(b, {4 * m.slot});
            equal_value(b.write_burst({m.base() + m.bytes}, {1}, {0}), okay, "null write");
        }
        round_trip(b, m.base() + (m.paged() ? m.slot : m.bytes) - 4, m.bytes - 4);
        scenario = "bursts";
        bursts(b, m);
        scenario = "snapshot";
        if (m.paged()) snapshot(b, m);
        scenario = "DMA";
        dma(b, m);
    } catch (const std::exception& e) {
        std::cerr << "FAIL " << mode << " seed=" << argv[2] << " case=" << scenario
                  << " cycle=" << b.cycles << " " << e.what() << '\n';
        return 1;
    }
    std::cout << "PASS capacity " << mode << " seed=" << argv[2]
              << " cycles=" << b.cycles << '\n';
}
