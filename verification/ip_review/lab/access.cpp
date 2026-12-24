#include "bus.hpp"
#include <iostream>
using namespace axi4;
constexpr Addr low = 1ull << 32, high = 2*low;
constexpr Addr dest = 0x1000;

static Word get(Bus& b, rb_dma_channel ch, rb_dma_reg reg) {
    return b.read_reg(rb_dma_offset(ch, reg));
}

static void start(Bus& b, rb_dma_channel ch, Addr ddr, unsigned length, unsigned addr = dest) {
    rb_dma_desc task;
    check(rb_dma_prepare(&task, 5, 3, addr, ddr, length), "prepare direct");
    b.write_reg(rb_dma_offset(ch, RB_IRQ_EN), 1);
    check(rb_dma_direct(Bus::store, &b, ch, &task), "direct");
}

static void finish(Bus& b, rb_dma_channel ch, unsigned progress, bool rejected) {
    b.until([&] { return b.d.irq & (1 << (ch-1)); }, "IRQ", 1000);
    equal_value(get(b,ch,RB_STATUS), rejected ? RB_ERROR : RB_DONE, "status");
    equal_value(get(b,ch,RB_ERR_CODE), rejected ? 1 : 0, "error");
    equal_value(get(b,ch,RB_PROGRESS), progress, "progress");
}

static void direct(bool out, Addr addr, unsigned n, unsigned accepted) {
    VerilatedContext context;
    Bus b(184);
    b.random_stalls = false;
    for (unsigned i = 0; i < n; ++i) {
        b.ddr.poke(addr + 4*i, 0x4400 + i);
        b.target.poke(ring(3,dest + i), 0xb000 + i);
    }
    auto ch = out ? RB_DMA_OUT : RB_DMA_IN;
    start(b,ch,addr,4*n);
    finish(b,ch,4*accepted,accepted!=n);
    equal_value(b.ddr.log.size(),accepted,"DDR count");
    equal_value(b.target.log.size(),accepted,"ring count");
    for (unsigned i = 0; i < n; ++i) {
        equal_value(b.ddr.peek(addr+4*i), (out && i<accepted ? 0xb000 : 0x4400)+i,"DDR result");
        equal_value(b.target.peek(ring(3,dest+i)), (!out && i<accepted ? 0x4400 : 0xb000)+i,"target result");
    }
    std::cout << (out ? "OUT" : "IN") << " addr=" << std::hex << addr << std::dec
              << " words=" << n << " committed=" << accepted << " cycles=" << b.cycles << "\n";
}

static void descriptor(Bus& b, Addr p, Addr data, unsigned word) {
    b.ddr.poke(p,Word(data));
    b.ddr.poke(p+4,Word(data>>32));
    b.ddr.poke(p+8,(3u<<25)|word);
    b.ddr.poke(p+12,4);
}

static void list(bool outside, bool cross, bool bad_entry, bool rejected) {
    VerilatedContext context;
    Bus b(184);
    b.random_stalls = false;
    Addr base = outside ? 0x8000 : cross ? high-16 : low+0x8000;
    Addr data = bad_entry ? high : low;
    descriptor(b,base,data,dest);
    descriptor(b,base+16,data+4,dest+1);
    b.ddr.poke(data,0xcafe);
    b.ddr.poke(data+4,0xbabe);
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_IRQ_EN),1);
    check(rb_dma_list(Bus::store,&b,RB_DMA_IN,base,2),"list");
    finish(b,RB_DMA_IN,rejected ? 0 : 4,rejected);
    equal_value(b.target.log.size(),rejected ? 0 : 2,"list writes");
    equal_value(b.ddr.log.size(),rejected ? (bad_entry ? 4 : 0) : 10,"list reads");
    if (!rejected) equal_value(b.target.peek(ring(3,dest+1)),0xbabe,"list data");
    std::cout << "list outside=" << outside << " cross=" << cross << " bad_entry=" << bad_entry
              << " read_beats=" << b.ddr.log.size() << " writes=" << b.target.log.size() << "\n";
}

// One-entry registered route from m1 to the same bridge's s_axi, local base zero.
// Hold the B response until the actual destination has returned its own response.
static void loopback(bool guarded) {
    VerilatedContext context;
    Bus b(184);
    b.random_stalls = false;
    b.hold_ddr = true;
    auto alias = rb_dma_offset(RB_DMA_IN,RB_IRQ_EN);
    b.target.poke(ring(3,dest),1);
    start(b,RB_DMA_OUT,alias,4);
    b.until([&]{return (b.d.m1_axi_awvalid && b.d.m1_axi_wvalid) || (b.d.irq & 2);},"route",200);
    if (!guarded) {
        equal_value(b.d.m1_axi_awaddr,alias,"alias");
        equal_value(b.d.m1_axi_awlen,0,"single beat");
        equal_value(b.d.m1_axi_wlast,1,"last");
        equal_value(b.d.m1_axi_awid,0,"ID");
        auto data=b.d.m1_axi_wdata;
        b.hold_ddr=false;
        b.tick();
        b.hold_ddr=true;
        b.d.m1_axi_bresp=b.write_burst({alias},{data});
        b.hold_ddr=false;
    }
    finish(b,RB_DMA_OUT,guarded ? 0 : 4,guarded);
    equal_value(get(b,RB_DMA_IN,RB_IRQ_EN), !guarded,"self write");
    equal_value(b.target.log.size(), !guarded,"source read");
    std::cout << "self mapped OUT to IN IRQ_EN=" << !guarded << " source_reads="
              << b.target.log.size() << "\n";
}

static void mixed_owner(bool interleave) {
    VerilatedContext context;
    Bus b(184);
    b.random_stalls=false;
    b.ddr.poke(low,0x1111);
    b.ddr.poke(low+4,0x2222);
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_IRQ_EN),1);
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_DDR_LO),0);
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_DDR_HI),1);
    if (interleave) b.write_reg(rb_dma_offset(RB_DMA_IN,RB_DDR_LO),4);
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_NODE),3);
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_RING_WORD),dest);
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_LENGTH_BYTES),4);
    b.write_reg(rb_dma_offset(RB_DMA_IN,RB_CTRL),RB_DIRECT);
    finish(b,RB_DMA_IN,4,false);
    equal_value(b.target.peek(ring(3,dest)), interleave ? 0x2222 : 0x1111,"owner result");
    std::cout << "interleaved=" << interleave << " value=" << std::hex
              << b.target.peek(ring(3,dest)) << std::dec << "\n";
}

int main(int argc,char**argv) {
    check(argc==2,"need variant");
    std::string v=argv[1];
    bool full=v=="range" || v=="low33", first=v=="start", guard=first||full;
    for (bool out : {false,true}) {
        direct(out,low,8,8);
        direct(out,high-4,1,1);
        direct(out,high-4,2,full ? 0 : first ? 1 : 2);
        direct(out,high,1,guard ? 0 : 1);
    }
    list(false,false,false,false);
    list(true,false,false,guard);
    list(false,true,false,full);
    list(false,false,true,guard);
    loopback(guard);
    mixed_owner(false);
    mixed_owner(true);
    std::cout << "PASS " << v << " 15 scenarios\n";
}
