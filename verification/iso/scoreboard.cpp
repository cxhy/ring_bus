#include "Vring_tb.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <map>
#include <random>
#include <string>
#include <vector>

using Word = uint32_t;
using Data = std::array<Word,8>;
enum Op { Read, Write, Broadcast, Sync };
struct Command {
    int op, dst, addr, words;
    Data data{};
};
struct Access {
    int target, addr;
    bool write;
    Word data;
};
struct Client {
    std::deque<Command> input;
    std::deque<Access> expected;
    bool busy = false;
    int status = 0, age = 0;
    Data result{};
};

Vring_tb dut;
Client client[3];
std::map<int,Word> memory[3];
std::mt19937 rng, timing;
int cycle, accepted, completed, canceled, reads, writes, waits, stalls;
int peak, reciprocal;
bool measuring;
std::vector<int> latency, total;
int admitted_at[3], longest_wait;

int hold = -1, block = -1;
bool always_ready;
bool waiting[3];
int burst_owner[3] = {-1,-1,-1};
int sync_cycle = -1;
uint64_t sync_value;
constexpr uint64_t mask = (1ULL<<39)-1;

void check(bool ok, const char *why, int node) {
    if (ok) return;
    std::cerr << "FAIL cycle=" << cycle << " node=" << node << " " << why << '\n';
    std::exit(1);
}

#include "wire.hpp"
WireMonitor wire;
bool baseline;
Word load(int node, int addr) {
    auto entry = memory[node].find(addr);
    if (entry != memory[node].end()) return entry->second;
    return 0xd1a52047u ^ (node*0xa35c721du) ^ (addr*0x52db8793u);
}

bool legal(int target, int addr, bool write) {
    return addr != (write ? 0x1325 : 0x1326) && !(write && target==2 && addr==0x88);
}

int fault(int addr) {
    return addr==0x1456 ? 2 : 0;
}

void send(int source, int op, int target, int addr, int words=1) {
    Command c{op,target,addr,words};
    for (auto &w : c.data) w=rng();
    client[source].input.push_back(c);
}

// Each concurrent source uses its own addresses. A response is predictable
// on admission regardless of the order in which targets serve their queues.
void accept(int source) {
    auto &p=client[source];
    check(!p.busy,"second outstanding command",source);
    auto c=p.input.front();
    p.input.pop_front();
    p.busy=true;
    p.status=0;
    p.result={};
    ++accepted;
    admitted_at[source]=cycle;
    if (measuring) longest_wait=std::max(longest_wait,p.age-1);
    if (c.op>Sync || (c.op<Broadcast ? c.dst>=3 || c.dst==source : c.dst!=63)
        || (c.op==Sync && c.words!=1)) {
        p.status=1;
    } else if (c.op==Sync) {
        sync_cycle=cycle;
        sync_value=(uint64_t(c.data[1])<<32 | c.data[0]) & mask;
    } else if ((c.addr<4096 && c.words!=1) || (c.addr & 4095)+c.words>4096
               || (c.op==Broadcast && c.addr>=4096)) {
        p.status=2;
    } else if (c.op==Broadcast) {
        for (int hop=1; hop<3; ++hop) {
            int node=(source+hop)%3;
            if (legal(node,c.addr,true)) p.expected.push_back({node,c.addr,true,c.data[0]});
            else p.status=2;
        }
    } else {
        bool wr=c.op==Write;
        for (int j=0; j<c.words; ++j) {
            if (!legal(c.dst,c.addr+j,wr)) {
                p.status=2;
                return;
            }
        }
        for (int j=0; j<c.words; ++j) {
            int addr=c.addr+j;
            p.expected.push_back({c.dst,addr,wr,c.data[j]});
            if (fault(addr)) {
                p.status=3;
                p.result={};
                break;
            }
            if (!wr) p.result[j]=load(c.dst,addr);
        }
    }
}

int mem_addr(int i) {
    return (dut.mem_sel[i]<<12) | dut.mem_addr[i];
}

void drive() {
    for (int i=0; i<3; ++i) {
        auto &q=client[i].input;
        dut.cmd_valid[i]=!q.empty();
        if (!q.empty()) {
            const auto &c=q.front();
            dut.cmd_op[i]=c.op;
            dut.cmd_dst[i]=c.dst;
            dut.cmd_addr[i]=c.addr;
            dut.cmd_len[i]=c.words-1;
            for (int j=0; j<8; ++j) dut.cmd_wdata[i][j]=c.data[j];
        }
        dut.rsp_ready[i]=i!=block && (always_ready || timing()%3!=0);
    }
    dut.eval();
    for (int i=0; i<3; ++i) {
        int reg=dut.bmi_addr_node[i], mem=mem_addr(i);
        dut.vld_reg_addr[i]=legal(i,reg,false);
        dut.vld_reg_wr_addr[i]=legal(i,reg,true);
        dut.vld_mem_addr[i]=legal(i,mem,false);
        dut.vld_mem_wr_addr[i]=legal(i,mem,true);
        dut.bmi_rd_data_node[i]=load(i,reg);
        dut.dev_ack[i]=(dut.bmi_rd[i] || dut.bmi_wr[i]) && i!=hold && timing()%3!=0;
        dut.mem_rd_data[i]=dut.dev_ack[i] ? load(i,mem) : timing();
        dut.dev_rsp[i]=dut.dev_ack[i] ? fault(mem) : 3;
    }
    dut.eval();
}

void observe_device(int i) {
    bool mem=dut.bmi_rd[i] || dut.bmi_wr[i];
    check(!waiting[i] || mem,"withdrew access before ack",i);
    if (!mem && !dut.bmi_rd_node[i] && !dut.bmi_wr_node[i]) return;
    int addr=mem ? mem_addr(i) : dut.bmi_addr_node[i];
    int owner=-1;
    for (int s=0; s<3; ++s) {
        const auto &events=client[s].expected;
        if (events.empty()) continue;
        const auto &e=events.front();
        if (e.target!=i || e.addr!=addr) continue;
        check(owner==-1,"ambiguous stimulus",i);
        owner=s;
    }
    check(owner>=0,"unexpected device access or beat order",i);
    check(burst_owner[i]<0 || burst_owner[i]==owner,"changed owner within burst",i);
    auto &events=client[owner].expected;
    const auto &e=events.front();
    bool wr=dut.bmi_wr[i] || dut.bmi_wr_node[i];
    check(mem==(addr>=4096) && wr==e.write,"device port or direction",i);
    if (wr) check(e.data==(mem ? dut.mem_wr_data[i] : dut.bmi_wr_data_node[i]),"write data",i);
    waiting[i]=mem && !dut.dev_ack[i];
    burst_owner[i]=owner;
    if (waiting[i]) {
        ++waits;
        return;
    }
    if (wr) {
        ++writes;
        if (!fault(addr)) memory[i][addr]=e.data;
    } else ++reads;
    events.pop_front();
    if (events.empty() || events.front().target!=i) burst_owner[i]=-1;
}

void edge() {
    dut.clk=1;
    dut.eval();
    dut.clk=0;
    dut.eval();
    ++cycle;
}

void step() {
    drive();
    int active=0;
    for (int i=0; i<3; ++i) {
        auto &p=client[i];
        check(!dut.link_fault[i],"link fault",i);
        if (p.busy || !p.input.empty()) check(++p.age<=4096,"per-source watchdog",i);
        if (dut.rsp_valid[i]) {
            check(p.busy && p.expected.empty(),"unexpected or premature response",i);
            check(dut.rsp_status[i]==p.status,"response status",i);
            for (int j=0; j<8; ++j) check(dut.rsp_rdata[i][j]==p.result[j],"response data",i);
        }
        if (dut.cmd_valid[i] && dut.cmd_ready[i]) accept(i);
        if (dut.rsp_valid[i] && dut.rsp_ready[i]) {
            p.busy=false;
            if (measuring) {
                latency.push_back(cycle-admitted_at[i]);
                total.push_back(p.age-1);
            }
            p.age=0;
            ++completed;
        } else if (dut.rsp_valid[i]) ++stalls;
        if (!p.expected.empty()) ++active;
    }
    peak=std::max(peak,active);
    for (int i=0; i<3; ++i) {
        if (client[i].expected.empty()) continue;
        int target=client[i].expected.front().target;
        const auto &other=client[target].expected;
        if (i<target && !other.empty() && other.front().target==i) ++reciprocal;
    }
    for (int i=0; i<3; ++i) observe_device(i);
    edge();
    if (!baseline) wire.sample();
}

void reset() {
    dut.rst_n=0;
    dut.inject=0;
    hold=block=-1;
    for (int i=0; i<3; ++i) {
        canceled+=client[i].busy;
        client[i]={};
        dut.cmd_valid[i]=dut.rsp_ready[i]=dut.dev_ack[i]=0;
        waiting[i]=false;
        burst_owner[i]=-1;
    }
    dut.eval();
    edge();
    for (int i=0; i<3; ++i)
        check(!dut.rsp_valid[i] && !dut.link_fault[i] && !dut.bmi_rd[i] && !dut.bmi_wr[i]
              && !dut.bmi_rd_node[i] && !dut.bmi_wr_node[i] && !dut.time_ticks[i],"reset",i);
    wire={};
    for (int i=0; i<3; ++i) check(dut.ring_out[i]==wire.prev[i],"reset token",i);
    dut.rst_n=1;
}

void drain() {
    for (;;) {
        bool active=false;
        for (const auto &p : client) active |= p.busy || !p.input.empty();
        if (!active) break;
        step();
    }
    check(accepted==completed+canceled,"completion accounting",-1);
}

void directed() {
    send(0,Write,1,0x28);
    send(0,Read,1,0x28);
    send(0,Read,0,0);
    send(0,Read,3,0);
    send(0,7,2,0);
    send(0,Write,2,0x27,2);
    send(0,Read,2,0x1ffe,4);
    send(0,Write,2,0x1321,8);
    send(0,Read,2,0x1321,8);
    send(0,Write,2,0x1453,8);
    send(0,Read,2,0x1453,8);
    send(0,Read,2,0x1453,3);
    drain();
    for (int i=0; i<3; ++i) {
        send(i,Broadcast,63,0x87);
        drain();
        send(i,Broadcast,63,0x88);
        drain();
        send(i,Sync,63,0);
        drain();
        for (int j=0; j<3; ++j)
            check(dut.time_ticks[j]==((sync_value+cycle-sync_cycle-1)&mask),"sync counter",j);
    }
    send(1,Write,2,0x2000,8);
    int before=writes;
    while (writes==before) step();
    hold=2;
    while (!waiting[2]) step();
    reset();
    send(1,Read,2,0x2000,8);
    block=1;
    while (!dut.rsp_valid[1]) step();
    for (int i=0; i<32; ++i) step();
    reset();
    send(1,Read,2,0x2000,8);
    drain();
}

void traffic() {
    int start=cycle;
    measuring=true;
    peak=reciprocal=0;
    for (int n=0; n<600; ++n) {
        for (int src=0; src<3; ++src) {
            int target=n<100 ? (src==2 ? 0 : 2) : (src+1+rng()%2)%3;
            int addr=((0x1ffd+src)<<12) + (rng()%64)*8;
            int words=1+rng()%8;
            if (n%10==0) {
                addr=src*256+rng()%32;
                words=1;
            }
            send(src,rng()%2 ? Read : Write,target,addr,words);
        }
    }
    drain();
    measuring=false;
    check(latency.size()==1800,"benchmark completion count",-1);
    std::sort(latency.begin(),latency.end());
    std::sort(total.begin(),total.end());
    std::cout << "offer_p95=" << total[1709] << " offer_max=" << total.back() << " ";
    std::cout << "p95=" << latency[1709] << " max=" << latency.back()
              << " grant_wait_max=" << longest_wait << " ";
    std::cout << "traffic=1800 cycles=" << cycle-start << " peak_with_device_work=" << peak
              << " reciprocal_cycles=" << reciprocal << std::endl;
}

void isolation() {
    hold=2;
    send(1,Write,2,0x3000,8);
    while (!waiting[2]) step();
    int start=cycle;
    send(0,Write,1,0x1010,8);
    send(0,Read,1,0x1010,8);
    while (client[0].busy || !client[0].input.empty()) {
        check(cycle-start<2048,"0->1 blocked by 1->2 with dev_ack[2]=0",0);
        step();
    }
    check(waiting[2] && client[1].busy,"lost stalled device",2);
    std::cout << "isolated_pair_cycles=" << cycle-start << '\n';
    hold=-1;
    drain();

    // Keep a response unconsumed while a peer needs the same target.
    block=1;
    send(1,Read,2,0x3000,8);
    while (!dut.rsp_valid[1]) step();
    send(0,Read,2,0x4000,8);
    while (client[0].busy || !client[0].input.empty()) step();
    block=-1;
    drain();

    // A transaction in the other direction must finish even while node 1
    // keeps the first word of 0->1 waiting for ack.
    hold=1;
    send(0,Read,1,0x6000,8);
    while (!waiting[1]) step();
    send(1,Write,0,0x7000,8);
    while (client[1].busy || !client[1].input.empty()) step();
    check(waiting[1] && client[0].busy,"lost reciprocal access",1);
    hold=-1;
    drain();
}

void fair_reply() {
    // Locally rejected commands can claim every token if we keep ready high.
    // A waiting reply must win against that continuous source.
    always_ready=true;
    for (int i=0; i<64; ++i) send(1,Read,1,0);
    send(0,Read,1,0x29);
    int start=cycle;
    while (!client[0].input.empty() || client[0].busy) {
        step();
        check(cycle-start<32,"reply starved by local commands",1);
    }
    drain();
    always_ready=false;
}

void contention() {
    hold=2;
    send(0,Write,2,0x5010,8);
    send(1,Write,2,0x5020,8);
    for (int i=0; i<100; ++i) step();
    check(waiting[2] && client[0].busy && client[1].busy,"two requests at stalled target",2);
    send(2,Sync,63,0);
    send(2,Read,0,0x5000,8);
    while (client[2].busy || !client[2].input.empty()) step();
    hold=-1;
    drain();
    for (int i=0; i<3; ++i) {
        send(i,Broadcast,63,0x90+i);
        send(i,Sync,63,0);
        send(i,Broadcast,63,0x1000);
        send(i,Broadcast,63,0x88+i);
    }
    drain();
    for (int src=0; src<2; ++src) send(src,Read,2,0x5010+16*src,8);
    drain();
}

void damaged(std::initializer_list<Flit> frame) {
    reset();
    dut.inject=1;
    dut.vld_reg_wr_addr[1]=1;
    for (Flit f : frame) {
        dut.fault_flit=f;
        dut.eval();
        check(!dut.bmi_wr_node[1] && !dut.bmi_wr[1],"damaged frame wrote device",1);
        edge();
    }
    for (int i=0; i<12; ++i) {
        dut.fault_flit=token;
        dut.eval();
        check(dut.link_fault[1] && !dut.cmd_ready[1] && !dut.ring_out[1] &&
              !dut.bmi_rd_node[1] && !dut.bmi_wr_node[1] && !dut.bmi_rd[1] && !dut.bmi_wr[1],
              "fault not contained",1);
        edge();
    }
}

void invalid_broadcast_reply() {
    // Capture node 1's broadcast, then substitute a parity-correct, impossible
    // register DEVICE response for its first leg. Let the request tail leave.
    reset();
    dut.cmd_valid[1]=1;
    dut.cmd_op[1]=Broadcast;
    dut.cmd_dst[1]=63;
    dut.cmd_addr[1]=0x12;
    dut.cmd_len[1]=0;
    dut.eval();
    check(dut.cmd_ready[1],"no initial token",1);
    edge();
    dut.cmd_valid[1]=0;
    dut.inject=1;
    dut.fault_flit=0;
    edge();
    edge();
    dut.fault_flit=encode((3ULL<<45)|(2ULL<<39)|(1ULL<<33)|(1ULL<<30)|(0x12ULL<<2)|3);
    edge();
    check(dut.link_fault[1] && !dut.rsp_valid[1],"accepted impossible broadcast status",1);
}

void completed_before_fault() {
    reset();
    block=1;
    send(1,Read,2,0x34);
    while (!dut.rsp_valid[1]) step();
    const auto expected=load(2,0x34);
    dut.inject=1;
    dut.fault_flit=token^1;
    edge();
    for (int k=0; k<8; ++k) {
        check(dut.link_fault[1] && dut.rsp_valid[1] && !dut.rsp_status[1] &&
              dut.rsp_rdata[1][0]==expected,"fault dropped a completed response",1);
        dut.fault_flit=0;
        dut.rsp_ready[1]=(k==7);
        edge();
    }
    check(!dut.rsp_valid[1] && dut.link_fault[1],"fault completion not consumed",1);
    client[1].busy=false;
    ++completed;
    for (int k=0; k<5; ++k) {
        edge();
        check(!dut.rsp_valid[1],"replayed completion after fault",1);
    }
    check(accepted==completed+canceled,"post-fault accounting",1);
}

void fault_tests() {
    Flit h=encode((2ULL<<45)|(1ULL<<33)|(1ULL<<30)|(7ULL<<2));
    Flit b=encode((4ULL<<45)|0x1234);
    completed_before_fault();
    invalid_broadcast_reply();
    damaged({token^1});
    damaged({h,b^1});
    damaged({h,b,0,token^1});
    damaged({h,encode((4ULL<<45)|(1ULL<<42))});
    damaged({h,0});
    damaged({h,encode((4ULL<<45)|(1ULL<<32))});
    damaged({encode((1ULL<<45)|1)});
    damaged({encode(7ULL<<45)});
    damaged({encode((3ULL<<45)|(1ULL<<33))});
    damaged({encode((2ULL<<45)|(1ULL<<33)|(2ULL<<30))});
    reset();
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc,argv);
    unsigned seed=std::stoul(argv[1]);
    std::cout << "seed=" << seed << std::endl;
    rng.seed(seed);
    timing.seed(seed ^ 0x835fac9du);
    baseline=argc==3 && std::string(argv[2])=="baseline";
    reset();
    directed();
    traffic();
    if (!baseline) {
        check(peak==3 && reciprocal>0,"missing overlap",-1);
        isolation();
        contention();
        fair_reply();
        fault_tests();
    }
    for (int i=0; i<128; ++i) step();
    std::cout << "PASS accepted=" << accepted << " completed=" << completed
              << " canceled=" << canceled << " device_reads=" << reads << " device_writes=" << writes
              << " wait_cycles=" << waits << " response_stalls=" << stalls << '\n';
}
