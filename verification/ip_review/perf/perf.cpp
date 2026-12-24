#include "bus.hpp"
#include <algorithm>
#include <iostream>

using namespace axi4;
using Count = unsigned;
constexpr Count words = 1024;
constexpr Addr ddr_base[] = {0x100000000ull, 0x200000000ull};
constexpr Addr table[] = {0x300000000ull, 0x400000000ull};
constexpr Word target_word[] = {0x1000, 0x2000};
constexpr Word probe = 0x4000;

struct Load {
    const char *name;
    unsigned mask, target_period, ddr_period;
    bool descriptors, cpu;
    Count per_desc = 8;
    bool periodic = false, align = false;
};

struct Run {
    Bus b;
    Load load;
    Count seed, limit, per_desc, entries;
    Count started[2]{}, finished[2]{}, wait[2]{}, longest[2]{}, grants[2]{}, ties[2]{};
    Count grants_while_waiting[2]{}, max_other = 0;
    Count burst_writes = 0, cpu_start = 0, last_aw = 0, last_w = 0;
    bool owner = true, in_seen = false;
    Words read_time, write_time;

    Run(Load load, Count seed, Count limit) : b(seed), load(load), seed(seed), limit(limit),
        per_desc(load.per_desc), entries(words / per_desc) {
        b.random_stalls = false;
    }

    void tick() {
        auto &d = b.d;
        Count t = b.cycles + 1;
        b.hold_ddr = (t + seed) % load.ddr_period != 0;
        // Directed contention only. Delay the first OUT B until the IN CHECK_LIST cycle.
        if (load.align && !in_seen && d.m1_axi_bready) b.hold_ddr = true;
        if (d.in_start) in_seen = true;
        b.hold_target = (t + seed) % load.target_period != 0;
        bool ar = d.s_axi_arvalid, aw = b.aw_done, w = b.sent;
        bool master_ar = d.m0_axi_arvalid, master_aw = d.m1_axi_awvalid;
        bool grants_now = !master_ar && !d.m0_axi_rready && (d.in_req || d.out_req);
        bool both = d.in_req && d.out_req;
        bool next = d.out_req && (!d.in_req || !owner);
        for (int i : {0,1})
            if ((i ? d.out_req : d.in_req) && !(d.m0_axi_rready && owner == i)) ++wait[i];
        b.tick();
        if (grants_now) {
            owner = next;
            check(d.m0_axi_arvalid, "missing M0 selection");
            check((d.m0_axi_araddr >= table[1]) == owner, "wrong M0 owner");
            if (both) ++ties[owner];
            if (wait[!owner]) ++grants_while_waiting[!owner];
        }
        if (master_ar && !d.m0_axi_arvalid) {
            check(d.m0_axi_arready && wait[owner], "M0 AR handshake");
            ++grants[owner];
            longest[owner] = std::max(longest[owner], wait[owner]);
            max_other = std::max(max_other, grants_while_waiting[owner]);
            check(grants_while_waiting[owner] <= 1, "M0 bypassed twice");
            grants_while_waiting[owner] = wait[owner] = 0;
        }
        if (master_aw && !d.m1_axi_awvalid) ++burst_writes;
        if (ar && !d.s_axi_arvalid) cpu_start = t;
        if (!aw && b.aw_done) last_aw = t;
        if (!w && b.sent) last_w = t;
        for (int i : {0,1})
            if (!finished[i] && (d.irq & (1u << i))) finished[i] = t;
    }

    Count write(Addr addr, Word data) {
        b.start_write({addr}, {data});
        while (b.writing) tick();
        equal_value(b.bresp, okay, "CPU BRESP");
        return std::max(last_aw,last_w);
    }

    Word read(Addr addr, bool measure = false) {
        b.start_read({addr});
        while (b.reading) tick();
        equal_value(b.replies.at(0).resp, okay, "CPU RRESP");
        if (measure) read_time.push_back(b.cycles - cpu_start);
        return b.replies[0].data;
    }

    Word pattern(int i, Count k) const {
        return (seed * 0x9e3779b9u) ^ (k * 0x85ebca6bu) ^ (i ? 0x55555555u : 0xaaaaaaaau);
    }

    void prepare(int i) {
        for (Count k = 0; k < words; ++k) {
            b.ddr.poke(ddr_base[i]+4*k, i ? ~pattern(i,k) : pattern(i,k));
            b.target.poke(ring(3,target_word[i]+k), i ? pattern(i,k) : ~pattern(i,k));
        }
        if (!load.descriptors) return;
        for (Count j = 0; j < entries; ++j) {
            rb_dma_desc desc{};
            check(rb_dma_prepare(&desc,5,3,target_word[i]+j*per_desc,
                                 ddr_base[i]+4*j*per_desc,4*per_desc), "encode descriptor");
            Addr a = table[i]+16*j;
            for (Word x : {desc.ddr_lo,desc.ddr_hi,desc.target,desc.length_bytes}) {
                b.ddr.poke(a,x);
                a += 4;
            }
        }
    }

    void configure(int i) {
        Addr a = ring(i+1,0);
        write(a+RB_IRQ_EN,1);
        if (load.descriptors) {
            write(a+RB_DESC_LO, Word(table[i]));
            write(a+RB_DESC_HI, table[i]>>32);
            write(a+RB_DESC_COUNT,entries);
        } else {
            write(a+RB_DDR_LO,Word(ddr_base[i]));
            write(a+RB_DDR_HI,ddr_base[i]>>32);
            write(a+RB_NODE,3);
            write(a+RB_RING_WORD,target_word[i]);
            write(a+RB_LENGTH_BYTES,4*words);
        }
    }

    void check_results() {
        equal_value(b.d.irq, load.mask, "IRQ");
        check(!b.d.link_fault && !b.d.target_fault, "link fault");
        for (int i : {0,1}) {
            bool enabled = load.mask & (1u << i);
            Count transfers = (enabled && load.descriptors) ? entries : 0;
            if (enabled && !i) transfers += words/std::min(limit,per_desc);
            equal_value(grants[i], transfers, "M0 bursts");
            if (!enabled) continue;
            check(started[i] && finished[i] > started[i], "DMA time");
            for (Count k = 0; k < words; ++k) {
                equal_value(b.target.peek(ring(3,target_word[i]+k)), pattern(i,k), "target data");
                equal_value(b.ddr.peek(ddr_base[i]+4*k), pattern(i,k), "DDR data");
            }
            Addr a = ring(i+1,0);
            equal_value(read(a+RB_STATUS), RB_DONE, "status");
            equal_value(read(a+RB_PROGRESS), 4*(load.descriptors ? per_desc : words), "progress");
            equal_value(read(a+RB_INDEX), load.descriptors ? entries-1 : 0, "index");
        }
        equal_value(burst_writes, load.mask & 2 ? words/std::min(limit,per_desc) : 0, "M1 bursts");
        Count channels = (load.mask & 1) + (load.mask >> 1);
        Count count = words*channels;
        equal_value(b.ddr.log.size(), count+(load.descriptors ? channels*entries*4 : 0), "DDR words");
        equal_value(b.target.log.size(), count+read_time.size()+write_time.size(), "target words");
    }

    void error_prefix() {
        Addr a = ring(1,0);
        prepare(0);
        configure(0);
        b.fail = ring(3,target_word[0]+5);
        write(a,RB_DIRECT);
        while (!b.d.irq) tick();
        equal_value(b.d.irq,1,"error IRQ");
        equal_value(read(a+RB_STATUS),RB_ERROR,"error status");
        equal_value(read(a+RB_ERR_CODE),7,"device error");
        Count prior = (5 / limit) * limit;
        Count progress = read(a+RB_PROGRESS);
        equal_value(progress,4*prior,"failed block progress");
        equal_value(read(a+RB_ERR_RING_WORD),target_word[0]+prior,"error word");
        equal_value(read(a+RB_ERR_DDR_LO),4*prior,"error DDR low");
        equal_value(read(a+RB_ERR_DDR_HI),1,"error DDR high");
        equal_value(b.target.log.size(),6,"stopped on device error");
        check(b.target.log.back().error,"missing failed strobe");
        equal_value(b.ddr.log.size(),prior+limit,"read through failed block");
        for (Count k=0; k<words; ++k)
            equal_value(b.target.peek(ring(3,target_word[0]+k)),
                        k < 5 ? pattern(0,k) : ~pattern(0,k),"partial destination value");
        std::cerr << "PASS prefix seed=" << seed << " limit=" << limit
                  << " progress=" << progress << " ddr_words=" << b.ddr.log.size()
                  << " stored=5\n";
    }

    void run(bool corrupt) {
        for (int i : {0,1}) if (load.mask & (1u << i)) prepare(i);
        Addr ping = ring(3,probe);
        b.target.poke(ping,seed);
        if (!load.mask) {
            for (Count k = 0; k < 256; ++k) {
                Count t = write(ping,seed+k);
                write_time.push_back(b.cycles-t);
                equal_value(read(ping,true),seed+k,"readback");
            }
        } else {
            for (int i : {0,1}) if (load.mask & (1u<<i)) configure(i);
            int lead = load.align ? 1 : int(seed & 1);
            for (int i : {lead, int(!lead)}) if (load.mask & (1u<<i)) {
                if (load.align && i == 0) while (!b.d.m1_axi_bready) tick();
                started[i] = write(ring(i+1,0),load.descriptors ? RB_LIST : RB_DIRECT);
            }
            if (load.periodic) {
                Count base = b.cycles;
                for (Count i = 0; i < 24; ++i) {
                    Count scheduled = base + i*192;
                    check(b.cycles <= scheduled, "probe missed slot");
                    while (b.cycles < scheduled) tick();
                    equal_value(read(ping,true),seed,"periodic CPU read");
                    equal_value(cpu_start,scheduled+1,"AR not immediately accepted");
                    check(!b.d.irq, "probe outside two-way DMA");
                }
            }
            while (!b.d.irq) {
                if (load.cpu) equal_value(read(ping,true), seed, "concurrent CPU read");
                else tick();
            }
            while (b.d.irq != load.mask) tick();
            if (corrupt && load.mask == 1) b.target.poke(ring(3,target_word[0]),~pattern(0,0));
        }
        check_results();
        if (load.align) check(ties[0], "missing IN tie grant");
        Count first = *std::max_element(started,started+2);
        if (load.mask == 3) first = std::min(started[0],started[1]);
        Count end = std::max(finished[0],finished[1]);
        std::sort(read_time.begin(),read_time.end());
        std::sort(write_time.begin(),write_time.end());
        auto pct = [](const Words &v, int p) { return v.empty() ? 0u : v[(v.size()*p-1)/100]; };
        std::cout << load.name << ',' << seed << ',' << limit;
        for (auto n : {end-first, end, finished[0]-started[0], finished[1]-started[1],
                       Count(read_time.size()),pct(read_time,50),pct(read_time,95),pct(read_time,100),
                       pct(write_time,50),pct(write_time,100),grants[0],grants[1],burst_writes,
                       longest[0],longest[1],ties[0],ties[1],max_other})
            std::cout << ',' << n;
        std::cout << '\n';
    }
};

int main(int argc, char **argv) {
    try {
        check(argc == 3 || argc == 4, "expected seed and block limit");
        const Load loads[] = {
            {"cpu",0,1,1,false,true}, {"in",1,1,1,false,false}, {"out",2,1,1,false,false},
            {"dual",3,1,1,false,false}, {"dual_cpu",3,1,1,false,true},
            {"peer8",3,8,1,false,true}, {"ddr4",3,1,4,false,true},
            {"list",3,1,1,true,true}, {"both",3,8,4,true,true},
            {"list_only",3,1,1,true,false}, {"short",3,1,8,true,true,1},
            {"tie",3,1,1,true,false,1,false,true},
            {"fixed",3,1,1,false,false,8,true}, {"fixed8",3,8,1,false,false,8,true},
            {"sw4",3,1,1,true,false,4,true}, {"sw4slow",3,8,1,true,false,4,true},
        };
        for (Load l : loads) {
            VerilatedContext context;
            Verilated::threadContextp(&context);
            Run(l,std::stoul(argv[1]),std::stoul(argv[2])).run(argc == 4);
        }
        VerilatedContext context;
        Verilated::threadContextp(&context);
        Run({"error",1,1,1,false,false},std::stoul(argv[1]),std::stoul(argv[2])).error_prefix();
    } catch (const std::exception &e) {
        std::cerr << "FAIL " << e.what() << '\n';
        return 1;
    }
}
