#include "bus.hpp"
#include <iostream>
using namespace axi4;

constexpr Addr table = 0x1000;
constexpr Word first = 4096;

void transfer(Bus &bus, rb_dma_channel channel, Addr data, Word word, Word bytes,
              bool inject = false) {
    rb_dma_desc desc{};
    check(rb_dma_prepare(&desc, 5, 3, word, data, bytes), "descriptor");
    Addr cursor = table;
    for (Word field : {desc.ddr_lo, desc.ddr_hi, desc.target, desc.length_bytes}) {
        bus.ddr.poke(cursor, field);
        cursor += 4;
    }

    auto read = [&](rb_dma_reg reg) { return bus.read_reg(rb_dma_offset(channel, reg)); };
    bus.write_reg(rb_dma_offset(channel, RB_IRQ_EN), 1);
    bus.ddr.log.clear();
    bus.target.log.clear();
    if (inject) bus.fail = ring(3, first + 2);
    check(rb_dma_list(Bus::store, &bus, channel, table, 1), "start list");
    Word status;
    bus.until([&] {
        status = read(RB_STATUS);
        return status == RB_ERROR || status == RB_DONE;
    }, "list timeout", 200);

    Word code = read(RB_ERR_CODE), index = read(RB_INDEX), progress = read(RB_PROGRESS);
    Addr ddr = read(RB_ERR_DDR_LO) | (Addr(read(RB_ERR_DDR_HI)) << 32);
    Word target = read(RB_ERR_RING_WORD), pending = read(RB_IRQ_STATUS);
    std::cout << (channel == RB_DMA_IN ? "IN" : "OUT")
              << " status=" << status << " code=" << code << " index=" << index
              << " progress=" << progress << " err_ddr=0x" << std::hex << ddr
              << std::dec << " err_word=" << target << " pending=" << pending << '\n';
    equal_value(status, inject ? RB_ERROR : RB_DONE, "status");
    equal_value(code, inject ? 7 : 0, "device error");
    equal_value(index, 0, "descriptor index");
    equal_value(progress, inject ? 0 : bytes, "completed bytes");
    equal_value(ddr, inject ? data : 0, "block start DDR");
    equal_value(target, inject ? word : 0, "block start word");
    equal_value(pending, 1, "pending");
    equal_value(bus.d.irq, 1u << (channel - 1), "IRQ line");
    bus.write_reg(rb_dma_offset(channel, RB_IRQ_STATUS), 1);
    equal_value(read(RB_IRQ_STATUS), 0, "W1C");
    equal_value(read(RB_STATUS), status, "retained result");

    equal_value(bus.ddr.log.size(), 4 + bytes / 4, "DDR count");
    unsigned i = 0;
    for (const auto &a : bus.ddr.log) {
        equal_value(a.write, i >= 4 && channel == RB_DMA_OUT, "DDR direction");
        equal_value(a.addr, i < 4 ? table + 4 * i : data + 4 * (i - 4), "DDR address");
        ++i;
    }
    equal_value(bus.target.log.size(), inject ? 3 : bytes / 4, "node count");
    i = 0;
    for (const auto &a : bus.target.log) {
        equal_value(a.addr, ring(3, word + i), "node address");
        equal_value(a.write, channel == RB_DMA_IN, "node direction");
        equal_value(a.error, inject && i == 2, "device response");
        ++i;
    }
}

int main() try {
    Bus bus(1);
    for (unsigned i = 0; i < 8; ++i) bus.ddr.poke(0x2000 + 4 * i, 81 + i);
    transfer(bus, RB_DMA_IN, 0x2000, first, 32, true);

    bus.fail = ~Addr(0);
    for (unsigned i = 0; i < 8; ++i)
        equal_value(bus.read_reg(ring(3, first + i)), i < 2 ? 81 + i : 0, "partial readback");
    transfer(bus, RB_DMA_IN, 0x2008, first + 2, 24);
    transfer(bus, RB_DMA_OUT, 0x3000, first, 32);
    for (unsigned i = 0; i < 8; ++i)
        equal_value(bus.ddr.peek(0x3000 + 4 * i), 81 + i, "round trip");
    std::cout << "PASS list recovery: 2 committed, 6 repaired, 8 returned\n";
} catch (const std::exception &ex) {
    std::cerr << "FAIL list recovery: " << ex.what() << '\n';
    return 1;
}
