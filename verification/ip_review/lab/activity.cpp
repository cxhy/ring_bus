#include "bus.hpp"
#include <iostream>
using namespace axi4;

int main(int argc, char **argv) {
    check(argc == 2, "seed required");
    unsigned seed = std::stoul(argv[1]);
    Bus b(seed);
    std::mt19937 rng(seed);
    Addr table=0x100008000ull;
    unsigned words=0;
    std::map<Addr,Word> expected;
    for (unsigned i=0;i<256;i++) {
        Addr src=0x200000000ull+8192*i+4*(rng()%1024);
        unsigned dest=(i+1)*4096+(rng()%4096), count=1+rng()%8;
        b.ddr.poke(table+16*i,Word(src));
        b.ddr.poke(table+16*i+4,Word(src>>32));
        b.ddr.poke(table+16*i+8,(3u<<25)|dest);
        b.ddr.poke(table+16*i+12,4*count);
        for (unsigned w=0;w<count;w++) {
            Word data=rng();
            b.ddr.poke(src+4*w,data);
            expected[ring(3,dest+w)]=data;
        }
        words+=count;
    }
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_IRQ_EN),1);
    check(rb_dma_list(Bus::store,&b,RB_DMA_IN,table,256),"list");
    while (!(b.d.irq&1)) {
        b.tick();
        std::cout << b.d.tap_remaining << ' ' << b.d.tap_ddr << ' ' << b.d.tap_ring << ' '
                  << unsigned(b.d.tap_plan) << '\n';
    }
    equal_value(b.read_reg(rb_dma_offset(RB_DMA_IN,RB_STATUS)),RB_DONE,"status");
    equal_value(b.target.log.size(),words,"commits");
    for (auto [addr,data] : expected) equal_value(b.target.peek(addr),data,"payload");
    std::cerr << "PASS seed=" << seed << " words=" << words << "\n";
}
