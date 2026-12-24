#include "bus.hpp"
#include <iostream>
using namespace axi4;

static void edge(Vaxi4_tb &d) {
    d.clk=0;
    d.eval();
    d.contextp()->timeInc(1);
    d.clk=1;
    d.eval();
    d.contextp()->timeInc(1);
}

static void fault() {
    VerilatedContext context;
    Bus b(184);
    b.d.inject=1;
    for (int i=0;i<2;i++) {
        edge(b.d);
        b.d.inject=0;
        equal_value(b.d.link_fault,1,"combined fault");
        equal_value(b.d.fault_map,1,"node zero");
    }
    b.reset();
    equal_value(b.d.fault_map,0,"reset fault map");
    std::cout << "PASS node 0 parity fault localized until reset\n";
}

#ifdef WATCH
static void wait_channel(unsigned bit) {
    VerilatedContext context;
    Bus b(184);
    auto &d = b.d;
    d.inject=0;
    b.random_stalls=false;
    b.hold_ddr=true;
    auto ch = bit < 2 ? RB_DMA_IN : RB_DMA_OUT;
    unsigned irq = 1u << (ch-1);
    b.target.poke(ring(3,0x1000),0x1234);
    b.write_reg(rb_dma_offset(ch,RB_IRQ_EN),1);
    b.write_reg(rb_dma_offset(ch,RB_DDR_HI),1);
    b.write_reg(rb_dma_offset(ch,RB_NODE),3);
    b.write_reg(rb_dma_offset(ch,RB_RING_WORD),0x1000);
    b.write_reg(rb_dma_offset(ch,RB_LENGTH_BYTES),4);
    b.start_write({rb_dma_offset(ch,RB_CTRL)},{1});
    b.until([&]{return d.m0_axi_arvalid || (d.m1_axi_awvalid && d.m1_axi_wvalid);},"request",200);

    // Immediately retire the other address/data handshakes. No DDR response yet.
    if (bit != 0) {
        d.m0_axi_arready=bit==1;
        d.m1_axi_awready=bit==3 || bit==4;
        d.m1_axi_wready=bit==2 || bit==4;
        if (d.m1_axi_wready) equal_value(d.m1_axi_wdata,0x1234,"W payload");
        edge(d);
        d.m0_axi_arready=d.m1_axi_awready=d.m1_axi_wready=0;
    }
    bool first_write_half=bit==2 || bit==3;
    for (int elapsed=1+first_write_half;elapsed<=80;elapsed++) {
        unsigned waits=d.m0_axi_arvalid | (d.m0_axi_rready<<1) | (d.m1_axi_awvalid<<2) |
                       (d.m1_axi_wvalid<<3) | (d.m1_axi_bready<<4);
        equal_value(waits,1u<<bit,"only selected channel waiting");
        edge(d);
        equal_value(d.stalled,elapsed>=64 ? 1u<<bit : 0,"flag at cycle 64");
        equal_value(d.irq,0,"no cancel");
    }
    if (bit==0 || first_write_half) {
        d.m0_axi_arready=bit==0;
        d.m1_axi_awready=bit==2;
        d.m1_axi_wready=bit==3;
        if (bit==3) equal_value(d.m1_axi_wdata,0x1234,"W payload");
        edge(d);
        d.m0_axi_arready=d.m1_axi_awready=d.m1_axi_wready=0;
    }
    equal_value(ch==RB_DMA_IN ? d.m0_axi_rready : d.m1_axi_bready,1,"awaiting completion");
    d.m0_axi_rvalid=ch==RB_DMA_IN;
    d.m0_axi_rlast=1;
    d.m0_axi_rdata=0x55aa;
    d.m1_axi_bvalid=ch==RB_DMA_OUT;
    edge(d);
    d.m0_axi_rvalid=d.m1_axi_bvalid=0;
    unsigned writes=0;
    for (int i=0;i<100 && !d.irq;i++) {
        if (d.mem_wr && d.ack) {
            equal_value(d.wr_data,0x55aa,"R payload");
            ++writes;
        }
        edge(d);
    }
    equal_value(d.irq,irq,"final IRQ");
    equal_value(writes,ch==RB_DMA_IN,"ring commit count");
    equal_value(d.stalled,1u<<bit,"flag sticky");
    b.reset();
    equal_value(d.stalled,0,"reset clears diagnostics");
    std::cout << "PASS wait bit=" << bit << " delay=80 threshold=64 release IRQ=" << irq << "\n";
}
#endif

int main() {
    fault();
#ifdef WATCH
    for (unsigned i=0;i<5;i++) wait_channel(i);
#endif
}
