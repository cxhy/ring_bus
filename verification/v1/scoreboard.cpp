#include <algorithm>
#include "Vring_tb.h"
#include <array>
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <map>
#include <random>
#include <vector>

using Word = uint32_t;
using Flit = uint64_t;
using Data = std::array<Word,8>;
using Links = std::array<Flit,3>;
constexpr Flit mask = (1ULL<<39)-1;
constexpr Flit token = (1ULL<<48) | (1ULL<<45);
enum Op { Read, Write, Broadcast, Sync };
struct Cmd {
    int op, dst, addr, len;
    Data data{};
};
struct Result {
    bool valid = false;
    int status = 0;
    Data data{};
};

Vring_tb d;
std::mt19937 rng, waits, sinks, invalid_data;
int cycle, accepted, completed, writes, stalls, backpressure;
int device_error;
bool always_ready = false;
bool measure = false;
std::array<int,3> started{};
std::vector<int> latencies;
int blocked = -1, hold_device = -1;
std::deque<Cmd> queue_in[3];
Result slot[3];
std::map<int,Word> storage[3];
std::map<int,Links> scheduled;
Links ticks{};
std::vector<int> order;

void check(bool ok, const char *what, int node, Flit got=0, Flit want=0) {
    if (ok) return;
    std::cerr << "FAIL cycle=" << cycle << " node=" << node << " " << what
              << std::hex << " got=0x" << got << " expected=0x" << want << "\n";
    std::exit(1);
}

Flit encode(Flit bits) { return bits | (Flit(__builtin_parityll(bits))<<48); }
Flit header(Flit kind, Flit src, Flit dst, Cmd c, int status) {
    return encode((kind<<45) | (src<<39) | (dst<<33) | (Flit(c.op)<<30)
                  | (Flit(c.len)<<27) | (Flit(c.addr)<<2) | status);
}
Flit body(int index, Word data) {
    return encode((4ULL<<45) | (Flit(index)<<42) | data);
}

bool legal(int i, int addr, bool wr) {
    // Distinct read and write holes. Node 2 vetoes one broadcast address.
    return (addr & 4095) != (wr ? 0x325 : 0x326) && !(i==2 && wr && addr==0x88);
}
Word read_word(int i, int addr) {
    auto it = storage[i].find(addr);
    if (it!=storage[i].end()) return it->second;
    return 0x83dd35a1u ^ (i*0x41414141u) ^ (addr*0x45d9f3bu);
}

// One transaction can use the links. Completed clients have independent slots.
struct Transfer {
    int src, target, arrived, finish, index;
    Cmd cmd;
    Result result;
    bool done, waiting;
    int checked;
} tx;
int token_at = 1;
int delay_left[3];

void posedge() {
    d.clk = 1;
    d.eval();
    d.clk = 0;
    d.eval();
}

void reset() {
    d.rst_n = d.inject = 0;
    for(int i=0; i<3; ++i) {
        queue_in[i].clear();
        slot[i] = {};
        d.cmd_valid[i] = d.rsp_ready[i] = d.dev_ack[i] = 0;
        delay_left[i] = 0;
    }
    ++cycle;
    d.eval();
    posedge();
    for(int i=0; i<3; ++i) {
        check(d.ring_out[i]==(i==0 ? token : 0), "reset token", i, d.ring_out[i], i==0 ? token : 0);
        check(!d.cmd_ready[i] && !d.rsp_valid[i] && !d.time_ticks[i] && !d.link_fault[i]
              && !d.bmi_rd[i] && !d.bmi_wr[i] && !d.bmi_rd_node[i] && !d.bmi_wr_node[i],
              "reset outputs", i);
    }
    scheduled.clear();
    tx = {};
    ticks = {};
    token_at = 1;
    blocked = hold_device = -1;
    d.rst_n = 1;
}

void drive() {
    for(int i=0; i<3; ++i) {
        d.cmd_valid[i] = !queue_in[i].empty();
        if (d.cmd_valid[i]) {
            const auto &c = queue_in[i].front();
            d.cmd_op[i]=c.op;
            d.cmd_dst[i]=c.dst;
            d.cmd_len[i]=c.len;
            d.cmd_addr[i]=c.addr;
            for (int j=0; j<8; ++j) d.cmd_wdata[i][j]=c.data[j];
        }
        d.rsp_ready[i] = i!=blocked && (always_ready || sinks()%4!=0);
    }
    d.eval();
    for(int i=0; i<3; ++i) {
        int reg = d.bmi_addr_node[i];
        int mem = (d.mem_sel[i]<<12) | d.mem_addr[i];
        d.vld_reg_addr[i]=legal(i,reg,false);
        d.vld_reg_wr_addr[i]=legal(i,reg,true);
        d.vld_mem_addr[i]=legal(i,mem,false);
        d.vld_mem_wr_addr[i]=legal(i,mem,true);
        d.bmi_rd_data_node[i]=read_word(i,reg);
        bool active = d.bmi_rd[i] || d.bmi_wr[i];
        d.dev_ack[i]=active && i!=hold_device && !delay_left[i];
        d.mem_rd_data[i]=d.dev_ack[i] ? read_word(i,mem) : invalid_data();
        d.dev_rsp[i]=d.dev_ack[i] ? (d.mem_addr[i]==0x456 ? device_error : 0) : 3;
        if (active && delay_left[i]) --delay_left[i];
    }
    d.eval();
}

// Schedule every link occupied by this packet, including the overlapping
// header and body on adjacent hops. The last word is sampled at the far end.
int packet(int from, int to, Flit hdr, const Data &data, int count) {
    int hops = (to+3-from)%3;
    for (int h=0; h<hops; ++h) {
        int link=(from+h)%3;
        scheduled[cycle+h][link]=hdr;
        for (int j=0; j<count; ++j)
            scheduled[cycle+h+j+1][link]=body(j,data[j]);
    }
    return cycle+hops+count;
}

void send_request(int from) {
    auto c=tx.cmd;
    bool bcast=c.op==Broadcast;
    tx.target=bcast ? (from+1)%3 : c.dst;
    int arrival=packet(from,tx.target,header(2,tx.src,c.dst,c,tx.result.status),
                       c.data,c.op==Read ? 0 : c.len+1);
    if (tx.target==tx.src) {
        tx.finish=arrival;
        tx.arrived=0;
        return;
    }
    tx.arrived=arrival;
    tx.done=tx.waiting=false;
    tx.index=tx.checked=0;
    if ((c.addr<4096 && c.len) || (c.addr&4095)+c.len>4095) tx.done=true;
    for (int j=0; j<=c.len; ++j)
        if (!legal(tx.target,c.addr+j,c.op!=Read)) tx.done=true;
    if (tx.done) tx.result.status=2;
}

void release_token(int i) {
    token_at=(i+1)%3;
    scheduled[cycle][i]=token;
}

void complete() {
    slot[tx.src]=tx.result;
    slot[tx.src].valid=true;
    release_token(tx.src);
    tx={};
}

void admit(int i, Cmd c) {
    ++accepted;
    started[i]=cycle;
    order.push_back(i);
    token_at=-1;
    tx={};
    tx.cmd=c;
    tx.src=i;
    if (c.op>Sync || (c.op<Broadcast ? c.dst>=3 || c.dst==i : c.dst!=63)
        || (c.op==Sync && c.len)) {
        tx.result.status=1;
        complete();
    } else if (c.op==Sync) {
        Flit value=(Flit(c.data[1])<<32 | c.data[0]) & mask;
        ticks[i]=value;
        for (int h=0; h<3; ++h)
            scheduled[cycle+h][(i+h)%3]=encode((5ULL<<45) | (Flit(i)<<39) | ((value+h+1)&mask));
        tx.finish=cycle+3;
    } else if ((c.op==Broadcast && (c.len || c.addr>=4096)) ||
               (c.addr<4096 && c.len) || (c.addr&4095)+c.len>4095) {
        tx.result.status=2;
        complete();
    } else send_request(i);
}

void device(int i) {
    auto c=tx.cmd;
    bool active=tx.arrived && cycle>tx.arrived && tx.target==i && !tx.done;
    bool mem=c.addr>=4096, wr=c.op!=Read;
    int addr=mem ? (d.mem_sel[i]<<12) | d.mem_addr[i] : d.bmi_addr_node[i];
    int strobes=d.bmi_rd_node[i]+2*d.bmi_wr_node[i]+4*d.bmi_rd[i]+8*d.bmi_wr[i];
    if (!strobes) {
        check(i!=tx.target || !tx.waiting,"dropped stalled memory access",i);
        if (active && tx.checked<=c.len && addr==c.addr+tx.checked) ++tx.checked;
        return;
    }
    check(active,"unexpected or repeated device access",i);
    check(tx.checked==c.len+1,"access before checking every address",i,tx.checked,c.len+1);
    int expected=(mem ? 4 : 1)*(wr ? 2 : 1);
    check(strobes==expected,"device strobes",i,strobes,expected);
    check(addr==c.addr+tx.index,"device address",i,addr,c.addr+tx.index);
    Word data=mem ? d.mem_wr_data[i] : d.bmi_wr_data_node[i];
    if (wr) check(data==c.data[tx.index],"write word",i,data,c.data[tx.index]);
    tx.waiting=mem && !d.dev_ack[i];
    if (tx.waiting) {
        ++stalls;
        return;
    }
    if (mem) delay_left[i]=waits()%6;
    if (mem && d.dev_rsp[i]) {
        tx.result.status=3;
        tx.result.data={};
        tx.done=true;
        return;
    }
    if (wr) {
        storage[i][addr]=data;
        ++writes;
    } else tx.result.data[tx.index]=read_word(i,addr);
    tx.done=(++tx.index>c.len);
}

void step() {
    ++cycle;
    drive();
    int grant=-1;
    for (int i=0; i<3; ++i) {
        auto &r=slot[i];
        bool ready=token_at==i && !r.valid;
        check(d.cmd_ready[i]==ready,"cmd_ready",i,d.cmd_ready[i],ready);
        if (ready && d.cmd_valid[i]) grant=i;
        check(d.rsp_valid[i]==r.valid,"rsp_valid",i,d.rsp_valid[i],r.valid);
        if (r.valid) {
            check(d.rsp_status[i]==r.status,"rsp_status",i,d.rsp_status[i],r.status);
            for (int j=0; j<8; ++j)
                check(d.rsp_rdata[i][j]==r.data[j],"rsp_rdata",i,d.rsp_rdata[i][j],r.data[j]);
            if (d.rsp_ready[i]) {
                if (measure) latencies.push_back(cycle-started[i]);
                r={};
                ++completed;
            } else ++backpressure;
        }
        device(i);
        Flit incoming=d.ring_out[(i+2)%3];
        ticks[i]=(ticks[i]+1)&mask;
        if (((incoming>>45)&7)==5 && ((incoming>>39)&63)!=Flit(i))
            ticks[i]=incoming&mask;
    }
    posedge();
    if (grant>=0) {
        admit(grant,queue_in[grant].front());
        queue_in[grant].pop_front();
    } else if (token_at>=0) release_token(token_at);
    else if (tx.finish==cycle) complete();
    else if (tx.arrived && cycle>=tx.arrived && tx.done && d.ring_out[tx.target]) {
        // CHECK / ACCESS latency is elastic. Once transmission starts, no gaps.
        if (tx.cmd.op==Broadcast) send_request(tx.target);
        else {
            int count=(tx.cmd.op==Read && !tx.result.status) ? tx.cmd.len+1 : 0;
            tx.finish=packet(tx.target,tx.src,header(3,tx.target,tx.src,tx.cmd,tx.result.status),
                             tx.result.data,count);
            tx.arrived=0;
        }
    }
    for (int i=0; i<3; ++i) {
        check(!d.link_fault[i],"unexpected link_fault",i);
        check(d.time_ticks[i]==ticks[i],"time_ticks",i,d.time_ticks[i],ticks[i]);
        check(d.ring_out[i]==scheduled[cycle][i],"ring_out",i,d.ring_out[i],scheduled[cycle][i]);
    }
    scheduled.erase(cycle);
}

void enqueue(int src,int op,int dst,int addr=0,int len=0) {
    Cmd c{op,dst,addr,len};
    for (auto &w:c.data) w=rng();
    queue_in[src].push_back(c);
}

void drain() {
    int start=cycle, before=completed;
    for (;;) {
        check(cycle-start<1000,"watchdog: no completion",token_at);
        step();
        if (before!=completed) {
            before=completed;
            start=cycle;
        }
        bool busy=token_at<0;
        for (int i=0; i<3; ++i) busy |= !queue_in[i].empty() || slot[i].valid;
        if (!busy) break;
    }
    for (int j=0; j<8; ++j) step();
}

void fault(std::vector<Flit> frame) {
    reset();
    d.inject=1;
    d.vld_reg_wr_addr[1]=1;
    for (auto f:frame) {
        ++cycle;
        d.fault_flit=f;
        d.eval();
        check(!d.bmi_wr_node[1] && !d.bmi_wr[1],"bad frame caused a write",1);
        posedge();
    }
    for (int j=0; j<12; ++j) {
        check(d.link_fault[1] && !d.cmd_ready[1] && !d.ring_out[1] &&
              !d.bmi_wr_node[1] && !d.bmi_rd_node[1] && !d.bmi_rd[1] && !d.bmi_wr[1],
              "fault isolation",1);
        d.fault_flit=token;
        d.cmd_valid[1]=1;
        d.eval();
        ++cycle;
        posedge();
    }
}

int main(int argc,char **argv) {
    auto seed=std::stoul(argv[1],nullptr,0);
    std::cout << "ring_tb seed=" << seed << std::endl;
    rng.seed(seed);
    device_error=1+seed%3;
    waits.seed(seed+1); sinks.seed(seed+2); invalid_data.seed(seed+3);
    auto hdr=header(2,0,1,Cmd{Write,1,7,0},0);
    fault({token^1});
    fault({hdr,body(0,0x1234)^1});
    fault({hdr,body(1,0x5678)});
    fault({hdr,0});
    fault({hdr,body(0,1),0,token^1}); // fault coincident with register access
    fault({hdr,encode((4ULL<<45)|(1ULL<<32))}); // nonzero reserved field
    fault({encode((1ULL<<45)|1)});
    fault({encode(7ULL<<45)});
    reset();
    hold_device=2;
    enqueue(1,Write,2,0x1abc,7);
    for(int j=0; j<60; ++j) step();
    check(tx.waiting,"reset during stall setup",2);
    reset();
    blocked=1;
    enqueue(1,Read,0,7);
    for(int j=0; j<40; ++j) step();
    check(slot[1].valid,"reset during response setup",1);
    reset();
    int base=accepted;
    order.clear();
    always_ready=true;
    for (int i=0; i<3; ++i)
        for (int j=0; j<12; ++j) enqueue(i,Write,(i+2)%3,0x1000+j*8,7);
    drain();
    check(order.size()==36,"sustained traffic",0);
    always_ready=false;
    // Compare arbitration with everyone ready for another transfer.
    for (int j=0; j<36; ++j)
        check(order[j]==(j+1)%3,"fairness",order[j],order[j],(j+1)%3);

    // W3: reproduce the full legacy queue scenario at a source that can stall.
    int before=completed, issued=accepted;
    hold_device=2;
    enqueue(1,Read,2,0x1abc);
    for (int j=0; j<16; ++j) step();
    check(tx.waiting,"memory not stalled",2);
    for (int j=0; j<9; ++j) enqueue(0,Write,2,0x40+j);
    for (int j=0; j<256; ++j) step();
    check(accepted==issued+1 && queue_in[0].size()==9,"over-admission",0);
    hold_device=-1;
    drain();
    check(completed==before+10,"missing request after backpressure",0);

    blocked=0;
    enqueue(0,Read,1,0x1000,7);
    enqueue(0,Read,1,0x1008,7);
    for (int j=0; j<16; ++j) enqueue(1,Read,0,j);
    for (int j=0; j<250; ++j) step();
    check(slot[0].valid && queue_in[1].empty(),"progress past blocked client",0);
    blocked=-1;
    drain();

    // The two formerly lost bytes of a 184-bit payload, padded to six words.
    for (Word pattern : {0u, 0xff000000u}) {
        enqueue(0,Write,1,0x1234,5);
        queue_in[0].back().data={0,pattern,0,pattern,0,0x00abcdef,0,0};
        enqueue(0,Read,1,0x1234,5);
    }
    for (int n=0; n<8; ++n) {
        enqueue(0,Write,2,0x1ffffff-n,n);
        enqueue(0,Read,2,0x1ffffff-n,n);
    }
    for (int op:{Read,Write}) {
        enqueue(0,op,1,0x1320,7);
        enqueue(0,op,1,0x1452,7);
        enqueue(0,op,1,0x1fff,1);
        enqueue(0,op,1,0x22,1);
        enqueue(0,op,0);
        enqueue(0,op,3);
    }
    enqueue(0,Read,1,0x1452,3);
    enqueue(0,Write,2,0x325);
    enqueue(0,Read,2,0x326);
    enqueue(0,Write,2,0x326);
    enqueue(0,Read,2,0x325);
    enqueue(0,7,1);
    enqueue(0,Broadcast,1);
    enqueue(0,Broadcast,63,3,1);
    enqueue(0,Broadcast,63,0x1000);
    enqueue(0,Broadcast,63,7);
    enqueue(1,Broadcast,63,0x88);
    enqueue(0,Sync,1);
    enqueue(0,Sync,63,0,1);
    enqueue(0,Sync,63,0x1234);
    queue_in[0].back().data.fill(0xffffffff);
    drain();
    int first=cycle;
    measure=true;
    for (int i=0; i<3; ++i) {
        for (int j=0; j<500; ++j) {
            int k=rng()%10;
            int op=k<8 ? k%2 : k-6;
            int addr=rng()%4096;
            if (k<6) addr|=(1+rng()%8191)<<12;
            enqueue(i,op,op>=Broadcast ? 63 : (i+1+rng()%2)%3,addr,k<6 ? rng()%8 : 0);
        }
    }
    drain();
    // Exclude the eight idle checks at the end of drain().
    int elapsed=cycle-first-8;
    check(latencies.size()==1500,"sample count",0);
    std::sort(latencies.begin(),latencies.end());
    std::cout << "mixed cycles=" << elapsed << " transactions/1k=" << 1500000.0/elapsed
              << " latency_p95=" << latencies[1424] << " max=" << latencies.back() << "\n";
    check(accepted-base==completed,"transaction conservation",0,completed,accepted-base);
    std::cout << "PASS completed=" << completed << " cancelled=" << base
              << " writes=" << writes << " memory_wait=" << stalls
              << " rsp_stalls=" << backpressure << " cycles=" << cycle << "\n";
}
