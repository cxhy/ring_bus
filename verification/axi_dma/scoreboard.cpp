#include "Vdma_tb.h"
#include <array>
#include <cstdint>
#include <deque>
#include <iostream>
#include <map>
#include <random>
#include <sstream>
#include <stdexcept>
#include <tuple>
#include <vector>

using U = uint32_t;
using Addr = uint64_t;
using Words = std::vector<U>;
constexpr U IN = 1, OUT = 2;
constexpr U CTRL=0, STATUS=4, DDR=8, NODE=0x10, WORD=0x14, LENGTH=0x18, PROGRESS=0x1c,
            ERROR=0x20, ENABLE=0x24, PENDING=0x28, BASE=0x2c, COUNT=0x34, INDEX=0x38,
            BAD_DDR=0x3c, BAD_WORD=0x44;

Addr ring(U id, U word) { return (Addr(id) << 27) | (Addr(word) << 2); }
Addr csr(U id, U offset) { return ring(id, 0) + offset; }

struct Task {
    Addr ddr;
    U node, word, bytes;
};
enum Kind { DDR_READ, RING_WRITE, RING_READ, DDR_WRITE };
enum Fault { OK, DENIED, DEVICE, TIMEOUT, AXI_ERROR };
struct Op {
    Kind kind;
    Addr addr;
    Words words;
    Fault fault = OK;
    U bad = 0;

    U status() const { return fault == OK ? 0 : fault == DENIED ? 2 : 3; }
    U count() const { return words.size(); }
};

struct Target {
    std::deque<U> queue;
    U beat = 0, waits = 0;
    bool frozen = false;
};

void check(bool ok, const char* label) {
    if (!ok) throw std::runtime_error(label);
}
void eq(Addr got, Addr expected, const char* label) {
    if (got == expected) return;
    std::ostringstream msg;
    msg << label << std::hex << " got 0x" << got << " expected 0x" << expected;
    throw std::runtime_error(msg.str());
}

struct Test {
    Vdma_tb d;
    std::mt19937 rng, data_rng;
    const char* scenario = "init";
    U cycles = 0, reads = 0, writes = 0, requests = 0, tasks = 0;
    std::deque<Op> plan[3];
    Target target[2];
    std::map<Addr,U> ring_mem;
    bool issued[3] = {}, check_irq[3] = {};
    U reply = 0, left = 0;

    U owner = 0, rd = 0, wr = 0;
    bool got_aw = false, hold_ar = false, hold_r = false, hold_b = false, hold_write = false;
    bool cpu_aw = false, cpu_w = false, cpu_ar = false;
    bool stall_b = false, stall_r = false;
    U bresp = 0, rresp = 0, rdata = 0;
    explicit Test(U seed): rng(seed), data_rng(seed ^ 0xab15451u) {}

    Op& front(U src, Kind k) {
        check(!plan[src].empty(), "unexpected or duplicated transaction");
        Op& op = plan[src].front();
        eq(op.kind, k, "transaction order");
        return op;
    }

    // The same request crosses ring_out before either target can execute it.
    void ring_request() {
        Addr h = d.ring_out;
        if (((h >> 45) & 7) != 2) return;
        U src = (h >> 39) & 63, dst = (h >> 33) & 63, op = (h >> 30) & 7;
        check(src < 3 && (dst == 3 || dst == 4) && op <= 1, "REQ endpoint/op");
        check(!issued[src], "second outstanding ring request");
        Op& req = front(src, op ? RING_WRITE : RING_READ);
        eq(ring(dst, (h >> 2) & 0x1ffffff), req.addr, "REQ address");
        eq(((h >> 27) & 7) + 1, req.count(), "REQ words");
        target[dst-3].queue.push_back(src);
        issued[src] = true;
        requests++;
    }

    void ring_response() {
        Addr h = d.ring_in;
        if (left) {
            eq((h >> 45) & 7, 4, "RSP data flit");
            const Op& op = plan[reply].front();
            eq(U(h), op.words[op.count()-left], "RSP data");
            if (--left == 0) {
                issued[reply] = false;
                plan[reply].pop_front();
            }
            return;
        }
        if (((h >> 45) & 7) != 3) return;
        U src = (h >> 39) & 63, dst = (h >> 33) & 63;
        if ((src == IN || src == OUT) && dst == 0) return;  // Local CSR reply to CPU.
        check((src == 3 || src == 4) && dst < 3 && issued[dst], "unsolicited RSP");
        const Op& op = plan[dst].front();
        eq(src, op.addr >> 27, "RSP source");
        eq(h & 3, op.status(), "RSP status");
        auto& q = target[src-3].queue;
        if (op.fault == DENIED) {
            check(!q.empty() && q.front() == dst, "denied request lost");
            q.pop_front();
        }
        check(q.empty() || q.front() != dst, "response before target access");
        if (op.kind == RING_READ && !op.status()) {
            reply = dst;
            left = op.count();
        } else {
            issued[dst] = false;
            plan[dst].pop_front();
        }
    }

    void drive_target(U i) {
        Target& t = target[i];
        Addr a = ring(i+3, d.word_addr[i]);
        bool deny = false, fail = false, freeze = t.frozen;
        if (!t.queue.empty()) {
            const Op& op = plan[t.queue.front()].front();
            if (a == op.addr + 4*op.bad) {
                deny = op.fault == DENIED;
                fail = op.fault == DEVICE;
                freeze |= op.fault == TIMEOUT;
            }
        }
        if (!deny) d.permitted |= 1 << i;
        d.dev_rsp[i] = fail ? 2 : 0;
        if (!freeze && (rng() & 3)) d.ack |= 1 << i;
        d.rd_data[i] = ring_mem[a];
    }

    void sample_target(U i) {
        Target& t = target[i];
        U mask = 1 << i;
        bool reg = (d.reg_wr | d.reg_rd) & mask;
        bool mem = (d.mem_wr | d.mem_rd) & mask;
        bool write = (d.reg_wr | d.mem_wr) & mask;
        if (t.queue.empty()) {
            check(!reg && !mem, "extra target access");
            return;
        }
        const Op& op = plan[t.queue.front()].front();
        // Permission failure rejects the complete block, including earlier words.
        if (op.fault == DENIED) {
            check(!reg && !mem, "denied block executed");
            return;
        }
        if (!reg && !mem) {
            check(!t.waits, "dropped pending Memory access");
            return;
        }
        eq(write, op.kind == RING_WRITE, "target direction");
        Addr a = ring(i+3, d.word_addr[i]);
        eq(a, op.addr + 4*t.beat, "target byte address");
        eq(reg, d.word_addr[i] < 4096, "register vs Memory");
        eq(write ? d.wr_data[i] : d.rd_data[i], op.words[t.beat], "target word");
        if (mem && !(d.ack & mask)) {
            if (++t.waits < 1024) return;
            check(op.fault == TIMEOUT, "unexpected timeout");
        } else if (write && !d.dev_rsp[i]) {
            ring_mem[a] = d.wr_data[i];
        }
        bool stop = op.fault != OK && op.bad == t.beat;
        t.waits = 0;
        if (++t.beat == op.count() || stop) {
            t.queue.pop_front();
            t.beat = 0;
        }
    }

    void drive_ddr() {
        d.m0_axi_arready = !hold_ar && (rng() & 1);
        if (!d.m0_axi_rvalid && owner && !hold_r && (rng() & 1)) {
            const Op& op = front(owner, DDR_READ);
            d.m0_axi_rvalid = 1;
            d.m0_axi_rdata = op.words[rd];
            d.m0_axi_rlast = rd+1 == op.count();
            d.m0_axi_rresp = op.fault == AXI_ERROR && rd == op.bad ? 2 : 0;
        }

        // Alternate W-first, AW-first and independent backpressure. A responder
        // may wait for either VALID before accepting the other channel.
        U mode = writes % 3;
        d.m1_axi_awready = !hold_write && (mode != 0 || wr) && (rng() & 1);
        d.m1_axi_wready = !hold_write && (mode != 1 || got_aw) && (rng() & 1);
        if (got_aw && !d.m1_axi_bvalid && !hold_b && (rng() & 1)) {
            const Op& op = front(OUT, DDR_WRITE);
            if (wr == op.count()) {
                d.m1_axi_bvalid = 1;
                d.m1_axi_bresp = op.fault == AXI_ERROR ? 3 : 0;
            }
        }
    }

    void sample_ddr() {
        if (d.m0_axi_arvalid) {
            check(!owner, "overlapping DDR reads");
            U src = 0;
            for (U id : {IN, OUT}) {
                if (plan[id].empty()) continue;
                const Op& op = plan[id].front();
                if (op.kind == DDR_READ && op.addr == d.m0_axi_araddr) src = id;
            }
            check(src, "unexpected DDR AR address or prefetch");
            eq(d.m0_axi_arlen + 1, front(src, DDR_READ).count(), "ARLEN beats");
            eq(d.m0_axi_arsize, 2, "ARSIZE");
            eq(d.m0_axi_arburst, 1, "ARBURST");
            if (d.m0_axi_arready) owner = src;
        }
        if (d.m0_axi_rvalid && d.m0_axi_rready) {
            rd++;
            if (d.m0_axi_rlast) {
                plan[owner].pop_front();
                owner = rd = 0;
                reads++;
            }
        }
        if (d.m1_axi_awvalid || d.m1_axi_wvalid) {
            const Op& op = front(OUT, DDR_WRITE);
            if (d.m1_axi_awvalid) {
                check(!got_aw, "duplicate AW before B");
                eq(d.m1_axi_awaddr, op.addr, "AWADDR");
                eq(d.m1_axi_awlen+1, op.count(), "AWLEN beats");
                eq(d.m1_axi_awsize, 2, "AWSIZE");
                eq(d.m1_axi_awburst, 1, "AWBURST");
                got_aw = d.m1_axi_awready;
            }
            if (d.m1_axi_wvalid) {
                check(wr < op.count(), "extra W before B");
                eq(d.m1_axi_wstrb, 15, "WSTRB");
                eq(d.m1_axi_wlast, wr+1 == op.count(), "WLAST");
                eq(d.m1_axi_wdata, op.words[wr], "WDATA");
                if (d.m1_axi_wready) wr++;
            }
        }
        if (d.m1_axi_bvalid && d.m1_axi_bready) {
            plan[OUT].pop_front();
            writes++;
            got_aw = false;
            wr = 0;
        }
    }

    auto outputs() const {
        return std::make_tuple(d.s_axi_awready, d.s_axi_wready, d.s_axi_arready,
            d.s_axi_bvalid, d.s_axi_bresp, d.s_axi_rvalid, d.s_axi_rdata, d.s_axi_rresp,
            d.m0_axi_arvalid, d.m0_axi_araddr, d.m0_axi_arlen, d.m0_axi_rready,
            d.m1_axi_awvalid, d.m1_axi_awaddr, d.m1_axi_awlen, d.m1_axi_bready,
            d.m1_axi_wvalid, d.m1_axi_wdata, d.m1_axi_wlast, d.m1_axi_wstrb);
    }

    void tick() {
        auto saved = outputs();
        d.s_axi_bready = !stall_b && (rng() & 1);
        d.s_axi_rready = !stall_r && (rng() & 1);
        drive_ddr();
        d.permitted = d.ack = 0;
        for (U i : {0,1}) drive_target(i);
        d.clk = 0;
        d.eval();
        check(saved == outputs(), "combinational change of AXI output");
        check(!d.link_fault && !d.target_fault, "link fault");
        check(!d.s_axi_bvalid || (cpu_aw && cpu_w), "unsolicited CPU B");
        check(!d.s_axi_rvalid || cpu_ar, "unsolicited CPU R");
        check(plan[0].empty() || (!d.s_axi_bvalid && !d.s_axi_rvalid), "premature CPU response");

        bool aw = d.s_axi_awvalid && d.s_axi_awready;
        bool w = d.s_axi_wvalid && d.s_axi_wready;
        bool ar = d.s_axi_arvalid && d.s_axi_arready;
        if (d.s_axi_rvalid && d.s_axi_rready) {
            cpu_ar = false;
            rresp = d.s_axi_rresp;
            rdata = d.s_axi_rdata;
        }
        if (d.s_axi_bvalid && d.s_axi_bready) {
            cpu_aw = cpu_w = false;
            bresp = d.s_axi_bresp;
        }
        if (aw) cpu_aw = true;
        if (w) cpu_w = true;
        if (ar) cpu_ar = true;
        bool r = d.m0_axi_rvalid && d.m0_axi_rready;
        bool b = d.m1_axi_bvalid && d.m1_axi_bready;
        for (U i : {0,1}) sample_target(i);
        ring_request();
        sample_ddr();
        ring_response();

        d.clk = 1;
        d.eval();
        cycles++;
        for (U id : {IN, OUT}) if (check_irq[id] && !plan[id].empty())
            check(!irq(id), "early interrupt");
        if (aw) { d.s_axi_awvalid = 0; d.s_axi_awaddr ^= 0x1ffffffffULL; }
        if (w)  { d.s_axi_wvalid = 0; d.s_axi_wdata ^= ~0u; d.s_axi_wstrb ^= 15; }
        if (ar) { d.s_axi_arvalid = 0; d.s_axi_araddr ^= 0x1ffffffffULL; }
        if (r)  { d.m0_axi_rvalid = 0; d.m0_axi_rdata ^= ~0u; d.m0_axi_rresp ^= 3; }
        if (b)  { d.m1_axi_bvalid = 0; d.m1_axi_bresp ^= 3; }
    }

    void idle(U n) { while (n--) tick(); }
    template<class F>
    void wait(F ready, const char* what) {
        for (U i = 0; i < 20000; i++) {
            if (ready()) return;
            tick();
        }
        throw std::runtime_error(what);
    }

    void reset() {
        d.rst_n = d.flip_parity = 0;
        d.s_axi_awvalid = d.s_axi_wvalid = d.s_axi_arvalid = 0;
        d.m0_axi_rvalid = d.m1_axi_bvalid = 0;
        d.clk = 0;
        d.eval();
        d.clk = 1;
        d.eval();
        cycles++;
        check(!d.link_fault && !d.irq && !d.target_fault, "reset fault/IRQ");
        check(!d.s_axi_bvalid && !d.s_axi_rvalid && !d.m0_axi_arvalid &&
              !d.m1_axi_awvalid && !d.m1_axi_wvalid, "reset VALID");
        d.rst_n = 1;
        cpu_aw = cpu_w = cpu_ar = false;
        stall_b = stall_r = false;
        got_aw = hold_ar = hold_r = hold_b = hold_write = false;
        owner = wr = rd = left = 0;
        for (U i : {0,1,2}) { plan[i].clear(); issued[i] = check_irq[i] = false; }
        for (Target& t : target) t = {};
        idle(10);
    }

    void wait_write(U expected = 0) {
        wait([&] {return !d.s_axi_awvalid && !d.s_axi_wvalid && !cpu_aw && !cpu_w;},
             "CPU write timeout");
        eq(bresp, expected, "CPU BRESP");
    }
    void write(Addr a, U data, U expected = 0, U strobe = 15) {
        d.s_axi_awaddr = a;
        d.s_axi_wdata = data;
        d.s_axi_wstrb = strobe;
        d.s_axi_awvalid = d.s_axi_wvalid = 1;
        wait_write(expected);
    }
    void wait_read(U expected = 0) {
        wait([&] {return !d.s_axi_arvalid && !cpu_ar;}, "CPU read timeout");
        eq(rresp, expected, "CPU RRESP");
    }
    void read(Addr a, U value, U expected = 0) {
        d.s_axi_araddr = a;
        d.s_axi_arvalid = 1;
        wait_read(expected);
        eq(rdata, value, "CPU RDATA");
    }
    void put64(Addr a, Addr value) {
        write(a, U(value));
        write(a+4, value >> 32);
    }
    void direct(U id, Task t) {
        put64(csr(id, DDR), t.ddr);
        write(csr(id, NODE), t.node);
        write(csr(id, WORD), t.word);
        write(csr(id, LENGTH), t.bytes);
    }
    void list(U id, Addr base, U count) {
        put64(csr(id, BASE), base);
        write(csr(id, COUNT), count);
    }
    void fetch(U id, Addr addr, Task t, bool reserved = false, Fault f = OK) {
        Words desc{U(t.ddr), U(t.ddr >> 32), (U(reserved) << 31) | (t.node << 25) | t.word, t.bytes};
        plan[id].push_back({DDR_READ, addr, desc, f, 1});
    }

    // Build the expected trace from the software task. Stop a block when
    // adding its next word would change the DDR or the ring page.
    void payload(U id, Task t, Fault fail = OK, U fail_word = 0) {
        U words = t.bytes/4;
        for (U i = 0; i < words;) {
            Addr a = t.ddr + 4*i, b = ring(t.node, t.word+i);
            Words data;
            U first = i;
            do {
                data.push_back(data_rng());
                if (id == OUT) ring_mem[ring(t.node, t.word+i)] = data.back();
                i++;
            } while (i < words && data.size() < 8 && ((t.ddr+4*i) & 4095) &&
                     ((t.word+i) & 4095));

            Fault fault = fail_word >= first && fail_word < i ? fail : OK;
            U bad = fault == OK ? 0 : fail_word-first;
            Op bus{id == IN ? RING_WRITE : RING_READ, b, data};
            Op ddr{id == IN ? DDR_READ : DDR_WRITE, a, data};
            if (fault == AXI_ERROR) { ddr.fault = fault; ddr.bad = bad; }
            else { bus.fault = fault; bus.bad = bad; }
            const Op& source = id == IN ? ddr : bus;
            plan[id].push_back(source);
            if (!source.fault) plan[id].push_back(id == IN ? bus : ddr);
            if (fault) return;
        }
    }

    bool irq(U id) const { return d.irq & (1 << (id-1)); }
    void start(U id, bool use_list = false) {
        check_irq[id] = !irq(id);
        write(csr(id, CTRL), use_list ? 3 : 1);
        check_irq[id] = true;
        tasks++;
    }
    void finish(U id, U progress, U index = 0, U error = 0, Addr ddr = 0, U word = 0) {
        wait([&] {return irq(id);}, "completion interrupt timeout");
        check(plan[id].empty(), "IRQ before all responses");
        read(csr(id, STATUS), error ? 4 : 2);
        read(csr(id, PROGRESS), progress);
        read(csr(id, INDEX), index);
        read(csr(id, ERROR), error);
        read(csr(id, BAD_DDR), U(ddr));
        read(csr(id, BAD_DDR+4), ddr >> 32);
        read(csr(id, BAD_WORD), word);
        read(csr(id, PENDING), 1);
        check(irq(id), "IRQ cleared by read");
        write(csr(id, PENDING), 1);
        check(!irq(id), "IRQ W1C failed");
        read(csr(id, PENDING), 0);
    }
    void reset_csrs() {
        for (U id : {IN, OUT}) {
            for (U off = 0; off <= BAD_WORD; off += 4) read(csr(id, off), 0);
            write(csr(id, ENABLE), ~0u);
            read(csr(id, ENABLE), 1);
        }
    }

    void cpu_tests() {
        scenario = "cpu";
        reset();
        reset_csrs();
        for (U id : {IN, OUT}) {
            write(csr(id, NODE), ~0u);
            write(csr(id, WORD), ~0u);
            read(csr(id, NODE), 63);
            read(csr(id, WORD), 0x1ffffff);
            write(csr(id, CTRL), 2);
            read(csr(id, CTRL), 0);
            read(csr(id, STATUS), 0);
            for (U off : {STATUS, PROGRESS, ERROR, INDEX, BAD_DDR, BAD_DDR+4, BAD_WORD})
                write(csr(id, off), 1, 2);
            for (U off : {0x48u, 0x4000u}) {
                write(csr(id, off), 1, 2);
                read(csr(id, off), 0, 2);
            }
        }
        for (U id : {0, 5, 32, 63}) {
            read(ring(id, 0), 0, 2);
            write(ring(id, 0), 1, 2);
        }
        Addr a = ring(3, 20);
        for (U strobe = 0; strobe < 15; strobe++) write(a, 42, 2, strobe);
        for (U misalignment : {1,2,3}) {
            write(a+misalignment, 42, 2);
            read(a+misalignment, 0, 2);
        }

        for (bool aw_first : {false,true}) {
            Addr dest = ring(4, aw_first ? 4096 : 4095);
            U v = data_rng();
            d.s_axi_awaddr = dest;
            d.s_axi_wdata = v;
            d.s_axi_wstrb = 15;
            d.s_axi_awvalid = aw_first;
            d.s_axi_wvalid = !aw_first;
            wait([&] {return cpu_aw || cpu_w;}, "first write half refused");
            read(csr(IN, NODE), 63);
            plan[0].push_back({RING_WRITE, dest, {v}});
            d.s_axi_awvalid = !aw_first;
            d.s_axi_wvalid = aw_first;
            stall_b = true;
            wait([&] {return d.s_axi_bvalid;}, "CPU B not offered");
            idle(15);
            stall_b = false;
            wait_write();
            plan[0].push_back({RING_READ, dest, {v}});
            stall_r = true;
            d.s_axi_araddr = dest;
            d.s_axi_arvalid = 1;
            wait([&] {return d.s_axi_rvalid;}, "CPU R not offered");
            idle(15);
            stall_r = false;
            wait_read();
            eq(rdata, v, "CPU readback");
        }
        plan[0].push_back({RING_WRITE, a, {4}, DENIED});
        write(a, 4, 2);
        a = ring(3, 0x1800);
        plan[0].push_back({RING_READ, a, {0}, DEVICE});
        read(a, 0, 2);

        U nr = 0, nw = 0;
        for (U limit = 0; limit < 5000 && (nr < 16 || nw < 16); limit++) {
            if (!cpu_ar && !d.s_axi_arvalid) {
                d.s_axi_araddr = csr(IN, ENABLE);
                d.s_axi_arvalid = 1;
            }
            if (!cpu_aw && !cpu_w && !d.s_axi_awvalid && !d.s_axi_wvalid) {
                d.s_axi_awaddr = csr(OUT, LENGTH);
                d.s_axi_wdata = nw;
                d.s_axi_wstrb = 15;
                d.s_axi_awvalid = d.s_axi_wvalid = 1;
            }
            tick();
            if (!cpu_ar && !d.s_axi_arvalid) {
                check(rresp == 0 && rdata == 1, "contended CPU read");
                nr++;
            }
            if (!cpu_aw && !cpu_w && !d.s_axi_awvalid && !d.s_axi_wvalid) {
                check(bresp == 0, "contended CPU write");
                nw++;
            }
        }
        check(nr >= 16 && nw >= 16, "CPU starvation");
        wait_write();
        wait_read();
    }

    void invalid_tests(U id) {
        scenario = "invalid";
        const Task invalid[] = {
            {0,3,4096,0}, {1,3,4096,4}, {4,3,4096,6}, {0,3,4095,8},
            {4,0,0,4}, {4,1,0,4}, {4,2,0,4}, {4,5,0,4}, {4,63,0,4},
            {~3ULL,4,4096,8}, {4,4,0x1ffffff,8}, {0,4,8192,0xfffffffc}
        };
        for (Task t : invalid) {
            direct(id, t);
            start(id);
            finish(id, 0, 0, 1, t.ddr, t.word);
        }
        for (auto [base, count] : std::array<std::pair<Addr,U>,4>{{
                 {0x1004,1}, {0x1000,0}, {0x1000,65536}, {~15ULL,2}}}) {
            list(id, base, count);
            start(id, true);
            finish(id, 0, 0, 1, base, 0);
        }
    }

    void direct_tests(U id) {
        scenario = "direct";
        const Task valid[] = {
            {0,4,0,4}, {~3ULL,4,0x1ffffff,4}, {~31ULL,3,0x1fffff8,32},
            {0xfffffff4,3,8190,84}, {0x23456789abcdefe0ULL,4,0x14000,60}
        };
        for (Task t : valid) {
            direct(id, t);
            payload(id, t);
            start(id);
            finish(id, t.bytes);
        }
        for (U n = 1; n <= 16; n++) {
            Task t{(Addr(data_rng()) << 32) + (data_rng() & 0x7ffffffc), U(3 + data_rng()%2),
                   U(4096 + data_rng()%8192), 4*n};
            direct(id, t);
            payload(id, t);
            start(id);
            finish(id, t.bytes);
        }
    }

    void error_tests(U id) {
        scenario = "block_error";
        Task t{0x2222333344448000ULL, 3, 0x12000, 84};
        direct(id, t);
        for (Fault fault : {DENIED, DEVICE, AXI_ERROR, TIMEOUT}) {
            if (fault == TIMEOUT) {
                reset();
                reset_csrs();
                direct(id, t);
            }
            payload(id, t, fault, 11);
            Words first = plan[id][0].words, second = plan[id][2].words;
            start(id);
            finish(id, 32, 0, fault == AXI_ERROR ? 3 : fault == DENIED ? 6 : 7,
                   t.ddr+32, t.word+8);
            if (id == IN) {
                for (U i = 0; i < 8; i++)
                    eq(ring_mem[ring(t.node,t.word+i)], first[i], "previous block lost");
                if (fault == DEVICE || fault == TIMEOUT)
                    for (U i = 0; i < 3; i++)
                        eq(ring_mem[ring(t.node,t.word+8+i)], second[i], "partial writes lost");
            }
        }
        reset();
        reset_csrs();
    }

    void list_tests(U id) {
        scenario = "list_error";
        Addr base = 0x4444fffffff0ULL;
        Task a{0x400,3,0,4}, b{0x2000,4,0x4000,96};
        list(id, base, 3);
        for (U mode = 0; mode < 4; mode++) {
            fetch(id, base, a);
            payload(id, a);
            Task second = b;
            if (mode == 1) second.bytes = 3;
            fetch(id, base+16, second, mode == 0, mode == 2 ? AXI_ERROR : OK);
            if (mode == 3) payload(id, b, AXI_ERROR, 9);
            start(id, true);
            if (mode == 2) finish(id, 0, 1, 2, base+16);
            else if (mode == 3) finish(id, 32, 1, 3, b.ddr+32, b.word+8);
            else finish(id, 0, 1, 1, b.ddr, b.word);
        }

        scenario = "list_limit";
        list(id, ~15ULL, 1);
        fetch(id, ~15ULL, a);
        payload(id, a);
        start(id, true);
        finish(id, 4);

        list(id, base, 65535);
        fetch(id, base, b, false, AXI_ERROR);
        start(id, true);
        finish(id, 0, 0, 2, base);
    }

    void both_lists() {
        scenario = "concurrent_lists";
        hold_ar = true;
        for (U id : {IN, OUT}) {
            Addr base = 0xfff0ULL + (Addr(id) << 36);
            list(id, base, 8);
            for (U i = 0; i < 8; i++) {
                Task t{(Addr(id) << 34) + 0x1ff4 + 4096*i, 3+i%2,
                       0x6000*id + 4096*i - 2, 72};
                if (i == 7) t = {t.ddr, 3, 8*id, 4};
                fetch(id, base + 16*i, t);
                payload(id, t);
            }
            start(id, true);
            read(csr(id, STATUS), 1);
        }
        hold_ar = false;
        for (U i = 0; i < 8; i++) {
            Addr a = ring(3 + i%2, 0x50000 + i);
            plan[0].push_back({RING_WRITE, a, {i}});
            write(a, i);
            plan[0].push_back({RING_READ, a, {i}});
            read(a, i);
        }
        finish(OUT, 4, 7);
        finish(IN, 4, 7);
    }

    void maximum_lists() {
        scenario = "maximum_lists";
        constexpr U count = 65535;
        hold_ar = true;
        for (U id : {IN, OUT}) {
            Addr base = id == IN ? 0x100000000ULL : 0ULL - 16ULL * count;
            list(id, base, count);
            for (U i = 0; i < count; ++i) {
                Task t{(Addr(id) << 40) + 4*i, id+2, 0x8000+i, 4};
                fetch(id, base + 16*i, t);
                payload(id, t);
            }
            start(id, true);
        }
        hold_ar = false;
        const U initial_reads = reads, initial_writes = writes;
        for (U i = 0; i < count*256 && !(irq(IN) && irq(OUT)); ++i) tick();
        finish(IN, 4, count-1);
        finish(OUT, 4, count-1);
        eq(reads-initial_reads, 3*count, "descriptor and payload burst count");
        eq(writes-initial_writes, count, "DDR write burst count");
        std::cout << "PASS simultaneous lists entries per channel=" << count << '\n';
    }

    void stalls() {
        scenario = "start_mask_busy";
        Task a{0x2020202020202000ULL,3,4096,36}, b{0x8040,4,0x3000,12};
        write(csr(IN, ENABLE), 0);
        direct(IN, {3,3,4096,4});
        start(IN);
        read(csr(IN, STATUS), 4);
        read(csr(IN, PENDING), 1);
        write(csr(IN, PENDING), 2);
        read(csr(IN, PENDING), 1);
        check(!irq(IN), "masked IRQ");
        write(csr(IN, ENABLE), 1);
        check(irq(IN), "unmasked pending IRQ missing");

        direct(IN, a);
        direct(OUT, b);
        payload(IN, a);
        hold_r = true;
        start(IN);
        wait([&] {return owner == IN;}, "DDR read not issued");
        for (U off : {CTRL, DDR, DDR+4, NODE, WORD, LENGTH, BASE, BASE+4, COUNT})
            write(csr(IN, off), 1, 2);
        write(csr(IN, ENABLE), 1);
        write(csr(IN, PENDING), 1);
        read(csr(IN, LENGTH), a.bytes);
        read(csr(IN, STATUS), 1);
        for (U off : {ERROR, INDEX, PROGRESS, PENDING, BAD_DDR, BAD_DDR+4, BAD_WORD})
            read(csr(IN, off), 0);
        check(!irq(IN), "busy IRQ");

        scenario = "slow_target";
        target[0].frozen = true;
        hold_r = false;
        wait([&] {return target[0].waits > 3;}, "Memory access not issued");
        payload(OUT, b);
        start(OUT);
        finish(OUT, b.bytes);
        Addr other = ring(4, 35);
        plan[0].push_back({RING_WRITE, other, {123}});
        write(other, 123);
        read(csr(IN, STATUS), 1);
        read(csr(IN, PROGRESS), 0);
        check(!irq(IN), "completion before Memory ack");
        target[0].frozen = false;
        finish(IN, a.bytes);

        scenario = "held_B";
        hold_b = hold_write = true;
        payload(OUT, b);
        start(OUT);
        wait([&] {return d.m1_axi_awvalid && d.m1_axi_wvalid;}, "AW/W depend on READY");
        idle(20);
        hold_write = false;
        wait([&] {return got_aw && wr == b.bytes/4;}, "DDR write handshake");
        payload(IN, a, AXI_ERROR, 0);
        start(IN);
        finish(IN, 0, 0, 3, a.ddr, a.word);
        read(csr(OUT, PROGRESS), 0);
        read(csr(OUT, STATUS), 1);
        check(!irq(OUT), "completion before B");
        hold_b = false;
        finish(OUT, b.bytes);
    }

    // Sweep W1C across completion. A later W1C can shorten the pulse but a
    // same-edge W1C must never suppress the event entirely.
    void interrupt_race() {
        scenario = "IRQ_W1C";
        Task b{0,4,4096,4};
        direct(OUT, b);
        for (U delay = 0; delay < 24; delay++) {
            hold_b = true;
            payload(OUT, b);
            start(OUT);
            wait([&] {return got_aw && wr == 1;}, "DDR write before W1C");
            check(!irq(OUT), "early OUT IRQ");
            d.s_axi_awaddr = csr(OUT, PENDING);
            d.s_axi_wdata = 1;
            d.s_axi_wstrb = 15;
            d.s_axi_awvalid = d.s_axi_wvalid = 1;
            idle(delay);
            hold_b = false;
            bool seen = false;
            for (U j = 0; j < 100; j++) {
                tick();
                seen |= irq(OUT);
            }
            wait_write();
            check(seen, "completion event lost to W1C");
            read(csr(OUT, STATUS), 2);
            read(csr(OUT, PENDING), irq(OUT));
            write(csr(OUT, PENDING), 1);
        }
    }

    void reset_tests() {
        scenario = "cancel";
        Task t{0x3c,4,0x12000,32};
        direct(IN, t);
        payload(IN, t);
        hold_r = true;
        start(IN);
        hold_r = false;
        wait([&] {return owner == IN && rd >= 2;}, "partial read");
        hold_r = true;
        idle(10);
        reset();
        reset_csrs();
        direct(OUT, t);
        payload(OUT, t);
        hold_b = true;
        start(OUT);
        wait([&] {return got_aw && wr == 8;}, "write before reset");
        d.s_axi_awaddr = csr(OUT, CTRL);
        d.s_axi_awvalid = 1;
        wait([&] {return cpu_aw;}, "pending CPU AW");
        reset();
        reset_csrs();

        target[1].frozen = true;
        direct(IN, t);
        payload(IN, t);
        start(IN);
        wait([&] {return target[1].waits > 1;}, "Memory before reset");
        stall_r = true;
        d.s_axi_araddr = csr(IN, STATUS);
        d.s_axi_arvalid = 1;
        wait([&] {return d.s_axi_rvalid;}, "held CPU R");
        reset();
        reset_csrs();

        scenario = "link_parity";
        d.flip_parity = 1;
        tick();
        check(d.link_fault, "unreported ring parity fault");
        reset();
        reset_csrs();
        direct(IN, t);
        payload(IN, t);
        start(IN);
        finish(IN, t.bytes);
    }

    void run() {
        cpu_tests();
        for (U id : {IN, OUT}) {
            invalid_tests(id);
            direct_tests(id);
            list_tests(id);
            error_tests(id);
        }
        both_lists();
        stalls();
        interrupt_race();
        reset_tests();
        if (Verilated::commandArgsPlusMatch("maximum_lists")[0]) maximum_lists();
        idle(100);
        for (auto& q : plan) check(q.empty(), "missing transaction");
        for (auto& t : target) check(t.queue.empty(), "missing target access");
        d.final();
    }
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    U seed = std::stoul(argv[1]);
    Test t(seed);
    std::cerr << "DMA seed=" << seed << std::endl;
    try {
        t.run();
    } catch (const std::exception& e) {
        std::cerr << "FAIL seed=" << seed << " case=" << t.scenario << " cycle=" << t.cycles
                  << " tasks=" << t.tasks << " " << e.what() << std::endl;
        return 1;
    }
    std::cout << "PASS seed=" << seed << " cycles=" << t.cycles << " starts=" << t.tasks
              << " DDR_reads=" << t.reads << " DDR_writes=" << t.writes
              << " external_REQ=" << t.requests << std::endl;
}
