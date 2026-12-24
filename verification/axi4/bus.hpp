#pragma once
#include "Vaxi4_tb.h"
#include "ring_dma.h"
#include <cstdint>
#include <map>
#include <random>
#include <sstream>
#include <stdexcept>
#include <utility>
#include <vector>

namespace axi4 {
using Addr = uint64_t;
using Word = uint32_t;
using Words = std::vector<Word>;
constexpr Word id_mask = (1u << AXI_ID_WIDTH) - 1;
constexpr Word okay = 0, slverr = 2;
enum Mode { fixed, incr, wrap, reserved };

inline Addr ring(unsigned node, Word word) {
    return (Addr(node) << 27) + 4ull * word;
}

inline void check(bool ok, const char *label) {
    if (!ok) throw std::runtime_error(label);
}

inline void equal_value(Addr got, Addr expected, const char *label) {
    if (got == expected) return;
    std::ostringstream msg;
    msg << label << " got 0x" << std::hex << got << " expected 0x" << expected;
    throw std::runtime_error(msg.str());
}

struct Burst {
    Addr addr;
    unsigned beats = 1;
    Mode mode = incr;
    Word id = 0;
    unsigned size = 2;
    bool lock = false;

    void validate() const {
        check(addr < (1ull << 33) && id <= id_mask && size < 8 &&
              beats >= 1 && beats <= 256, "request exceeds AXI wire width");
    }
};

struct Reply { Word data, resp; };
struct Access { bool write; Addr addr; Word data; bool error; };

class Memory {
    std::map<Addr, Word> words;
public:
    std::vector<Access> log;

    Word peek(Addr addr) const {
        auto it = words.find(addr);
        return it == words.end() ? 0 : it->second;
    }
    void poke(Addr addr, Word value) { words[addr] = value; }

    void sample(bool write, Addr addr, Word data, bool error = false) {
        log.push_back({write, addr, data, error});
        if (write && !error) poke(addr, data);
    }
};

class Bus {
public:
    Vaxi4_tb d;
    Memory target, ddr;
    Addr deny = ~Addr(0), fail = ~Addr(0);
    bool hold_aw = false, hold_w = false, hold_b = false, hold_r = false;
    bool hold_target = false, hold_ddr = false, random_stalls = true;
    unsigned cycles = 0, cpu_requests = 0, sent = 0;
    bool reading = false, writing = false, aw_done = false;
    std::vector<Reply> replies;
    Word bresp = 0;

    explicit Bus(unsigned seed) : rng(seed) { reset(); }
    ~Bus() { d.final(); }

    void reset() {
        d.rst_n = 0;
        d.s_axi_awvalid = d.s_axi_wvalid = d.s_axi_arvalid = 0;
        d.s_axi_rready = d.s_axi_bready = 0;
        d.m0_axi_arready = d.m0_axi_rvalid = d.m1_axi_awready = 0;
        d.m1_axi_wready = d.m1_axi_bvalid = 0;
        d.m0_axi_rid = d.m1_axi_bid = 0;
        d.m0_axi_rresp = d.m1_axi_bresp = d.dev_rsp = 0;
        d.permitted = d.ack = 1;
        reading = writing = aw_done = ar_done = false;
        hold_aw = hold_w = hold_b = hold_r = hold_target = hold_ddr = false;
        sent = rd_left = wr_count = 0;
        wr_last = false;
        wr_data.clear();
        replies.clear();
        edge();
        check(!d.s_axi_bvalid && !d.s_axi_rvalid && !d.m0_axi_arvalid &&
              !d.m1_axi_awvalid && !d.m1_axi_wvalid && !d.irq, "VALID/IRQ after reset");
        d.rst_n = 1;
    }

    void start_read(Burst a) {
        a.validate();
        check(!reading, "read slot busy");
        reading = true;
        ar_done = false;
        replies.clear();
        ar = a;
        d.s_axi_araddr = a.addr;
        d.s_axi_arid = a.id;
        d.s_axi_arlen = a.beats - 1;
        d.s_axi_arburst = a.mode;
        d.s_axi_arsize = a.size;
        d.s_axi_arlock = a.lock;
        d.s_axi_arcache = rng() & 15;
        d.s_axi_arprot = rng() & 7;
        d.s_axi_arqos = rng() & 15;
        d.s_axi_arregion = rng() & 15;
        d.s_axi_arvalid = 1;
    }

    void start_write(Burst a, Words data, Words strobes = {}, int invert_last = -1) {
        a.validate();
        check(!writing && a.beats == data.size(), "write slot busy or wrong beat count");
        if (strobes.empty()) strobes.assign(a.beats, 15);
        check(strobes.size() == data.size(), "wrong strobe count");
        for (auto mask : strobes) check(mask <= 15, "invalid strobe");
        writing = true;
        aw_done = false;
        sent = 0;
        aw = a;
        payload = std::move(data);
        masks = std::move(strobes);
        wrong_last = invert_last;
        d.s_axi_awaddr = a.addr;
        d.s_axi_awid = a.id;
        d.s_axi_awlen = a.beats - 1;
        d.s_axi_awburst = a.mode;
        d.s_axi_awsize = a.size;
        d.s_axi_awlock = a.lock;
        d.s_axi_awcache = rng() & 15;
        d.s_axi_awprot = rng() & 7;
        d.s_axi_awqos = rng() & 15;
        d.s_axi_awregion = rng() & 15;
    }

    void tick() {
        check(++cycles <= 10000000, "simulation timeout");
        if (writing && !aw_done && !hold_aw && ready()) d.s_axi_awvalid = 1;
        if (writing && sent < aw.beats && !d.s_axi_wvalid && !hold_w && ready()) {
            d.s_axi_wvalid = 1;
            d.s_axi_wdata = payload[sent];
            d.s_axi_wstrb = masks[sent];
            d.s_axi_wlast = (sent + 1 == aw.beats) != (int(sent) == wrong_last);
        }
        d.s_axi_bready = !hold_b && ready();
        d.s_axi_rready = !hold_r && ready();
        drive_ddr();
        d.clk = 0;
        d.eval();
        Addr addr = ring(3, d.word_addr);
        d.permitted = addr != deny;
        d.ack = !hold_target && ready();
        d.dev_rsp = addr == fail ? 2 : 0;
        d.rd_data = target.peek(addr);
        d.eval();

        check(!d.link_fault && !d.target_fault, "ring fault");
        if (((d.ring_out >> 39) & 0x1ff) == (2 << 6)) ++cpu_requests;
        if (d.reg_rd || d.reg_wr || ((d.mem_rd || d.mem_wr) && d.ack)) {
            bool write = d.reg_wr || d.mem_wr;
            equal_value(d.reg_wr || d.reg_rd, d.word_addr < 4096, "target page");
            target.sample(write, addr, write ? d.wr_data : d.rd_data,
                          (d.mem_wr || d.mem_rd) && d.dev_rsp);
        }

        if (d.s_axi_rvalid) {
            check(reading && ar_done, "unexpected R");
            equal_value(d.s_axi_rid, ar.id, "RID");
            equal_value(d.s_axi_rlast, replies.size() + 1 == ar.beats, "RLAST");
            if (d.s_axi_rready) {
                replies.push_back({d.s_axi_rdata, d.s_axi_rresp});
                if (d.s_axi_rlast) reading = false;
            }
        }
        if (d.s_axi_bvalid) {
            check(writing && aw_done && sent == aw.beats, "early or unexpected B");
            equal_value(d.s_axi_bid, aw.id, "BID");
            if (d.s_axi_bready) {
                bresp = d.s_axi_bresp;
                writing = false;
            }
        }

        bool take_ar = d.s_axi_arvalid && d.s_axi_arready;
        bool take_aw = d.s_axi_awvalid && d.s_axi_awready;
        bool take_w = d.s_axi_wvalid && d.s_axi_wready;
        bool take_r = d.m0_axi_rvalid && d.m0_axi_rready;
        bool take_b = d.m1_axi_bvalid && d.m1_axi_bready;
        sample_ddr();
        edge();
        if (take_ar) {
            ar_done = true;
            d.s_axi_arvalid = 0;
        }
        if (take_aw) {
            aw_done = true;
            d.s_axi_awvalid = 0;
        }
        if (take_w) {
            ++sent;
            d.s_axi_wvalid = 0;
        }
        poison_idle_payloads(take_ar, take_aw, take_w);
        if (take_r) d.m0_axi_rvalid = 0;
        if (take_b) d.m1_axi_bvalid = 0;
    }

    template<class Predicate>
    void until(Predicate done, const char *label, unsigned limit = 100000) {
        while (!done()) {
            check(limit-- != 0, label);
            tick();
        }
    }

    std::vector<Reply> read_burst(Burst a) {
        start_read(a);
        until([&]{ return !reading; }, "read timeout");
        return replies;
    }

    Word write_burst(Burst a, Words data, Words strobes = {}, int invert_last = -1) {
        start_write(a, std::move(data), std::move(strobes), invert_last);
        until([&]{ return !writing; }, "write timeout");
        return bresp;
    }

    Word read_reg(Addr addr) {
        auto r = read_burst({addr}).front();
        equal_value(r.resp, okay, "register RRESP");
        return r.data;
    }

    void write_reg(Addr addr, Word value) {
        equal_value(write_burst({addr}, {value}), okay, "register BRESP");
    }

    static bool store(void *bus, Addr addr, Word data) {
        return static_cast<Bus *>(bus)->write_burst({addr}, {data}) == okay;
    }

private:
    std::mt19937 rng;
    Burst ar{}, aw{};
    Words payload, masks;
    int wrong_last = -1;
    bool ar_done = false;
    Addr rd_addr = 0, wr_addr = 0;
    unsigned rd_left = 0, wr_count = 0;
    Words wr_data;
    bool wr_last = false;

    bool ready() { return !random_stalls || (rng() & 1); }

    void edge() {
        d.clk = 0;
        d.eval();
        d.contextp()->timeInc(1);
        d.clk = 1;
        d.eval();
        d.contextp()->timeInc(1);
    }

    void poison_idle_payloads(bool take_ar, bool take_aw, bool take_w) {
        if (take_ar) {
            d.s_axi_araddr ^= 0x1fffffffcull;
            d.s_axi_arid ^= id_mask;
            d.s_axi_arlen ^= 255;
            d.s_axi_arburst ^= 3;
            d.s_axi_arsize ^= 7;
        }
        if (take_aw) {
            d.s_axi_awaddr ^= 0x1fffffffcull;
            d.s_axi_awid ^= id_mask;
            d.s_axi_awlen ^= 255;
            d.s_axi_awburst ^= 3;
            d.s_axi_awsize ^= 7;
        }
        if (take_w) {
            d.s_axi_wdata = ~d.s_axi_wdata;
            d.s_axi_wstrb ^= 15;
            d.s_axi_wlast ^= 1;
        }
    }

    void drive_ddr() {
        d.m0_axi_arready = !hold_ddr && !rd_left && ready();
        if (rd_left && !d.m0_axi_rvalid && !hold_ddr && ready()) {
            d.m0_axi_rvalid = 1;
            d.m0_axi_rdata = ddr.peek(rd_addr);
            d.m0_axi_rlast = rd_left == 1;
        }
        d.m1_axi_awready = !hold_ddr && !wr_count && ready();
        d.m1_axi_wready = !hold_ddr && !wr_last && ready();
        if (wr_count && wr_data.size() == wr_count && !hold_ddr && ready())
            d.m1_axi_bvalid = 1;
    }

    static void check_ddr(Addr addr, unsigned len, unsigned size, unsigned burst) {
        check(!(addr & 3) && len < 8 && size == 2 && burst == incr &&
              (addr & 4095) + 4 * (len + 1) <= 4096, "invalid DDR burst");
    }

    void sample_ddr() {
        if (d.m0_axi_arvalid && d.m0_axi_arready) {
            check_ddr(d.m0_axi_araddr, d.m0_axi_arlen, d.m0_axi_arsize, d.m0_axi_arburst);
            rd_addr = d.m0_axi_araddr;
            rd_left = 1 + d.m0_axi_arlen;
        }
        if (d.m0_axi_rvalid && d.m0_axi_rready) {
            ddr.sample(false, rd_addr, d.m0_axi_rdata);
            rd_addr += 4;
            --rd_left;
        }
        if (d.m1_axi_awvalid && d.m1_axi_awready) {
            check_ddr(d.m1_axi_awaddr, d.m1_axi_awlen, d.m1_axi_awsize, d.m1_axi_awburst);
            wr_addr = d.m1_axi_awaddr;
            wr_count = 1 + d.m1_axi_awlen;
        }
        if (d.m1_axi_wvalid && d.m1_axi_wready) {
            equal_value(d.m1_axi_wstrb, 15, "DDR WSTRB");
            wr_data.push_back(d.m1_axi_wdata);
            check(wr_data.size() <= 8, "DDR write length");
            wr_last = d.m1_axi_wlast;
        }
        if (wr_count)
            check(wr_last ? wr_count == wr_data.size() : wr_count > wr_data.size(),
                  "DDR WLAST mismatch");
        if (d.m1_axi_bvalid && d.m1_axi_bready) {
            for (unsigned i = 0; i < wr_count; ++i)
                ddr.sample(true, wr_addr + 4 * i, wr_data[i]);
            wr_data.clear();
            wr_count = 0;
            wr_last = false;
        }
    }
};
}
