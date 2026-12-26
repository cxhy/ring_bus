#include "bus.hpp"
#include <iostream>
using namespace axi4;
int main() try {
    Bus bus(1);
    Addr reg = ring(3, 1);
    bus.write_reg(reg, 42);
    equal_value(bus.read_reg(reg), 42, "register");

    Burst request{ring(3, 4096), 2, incr, id_mask};
    equal_value(bus.write_burst(request, {10, 20}), okay, "write");
    auto reply = bus.read_burst(request);
    equal_value(reply.at(0).resp, okay, "first RRESP");
    equal_value(reply.at(0).data, 10, "first RDATA");
    equal_value(reply.at(1).resp, okay, "second RRESP");
    equal_value(reply.at(1).data, 20, "second RDATA");

    bus.ddr.poke(0x1000, 99);
    rb_dma_desc task{};
    check(rb_dma_prepare(&task, 5, 3, 1, 0x1000, 4), "prepare");
    check(rb_dma_direct(Bus::store, &bus, RB_DMA_IN, &task), "start");
    bus.until([&]{ return bus.read_reg(rb_dma_offset(RB_DMA_IN, RB_STATUS)) == RB_DONE; },
              "DMA completion", 100);
    equal_value(bus.target.peek(reg), 99, "DMA write");
    std::cout << "PASS AXI4 example, register 42, burst 10/20, DMA IN 99\n";
} catch (const std::exception& ex) {
    std::cerr << "FAIL AXI4 example, " << ex.what() << '\n';
    return 1;
}
