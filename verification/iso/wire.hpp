#pragma once
#include <cstdint>

using Flit = uint64_t;
constexpr Flit encode(Flit f) { return f | (Flit(__builtin_parityll(f))<<48); }
constexpr Flit token=encode(1ULL<<45);
constexpr int kind(Flit f) { return (f>>45)&7; }

// Decode link outputs independently of the RTL. Follow the unique permission
// from a token through the sender's payload or through a complete sync tour.
struct WireMonitor {
    int owner=0, remaining=0, sync=-1;
    struct Stream { int src, dst, next, count; };
    Stream streams[3]{};
    Flit prev[3]{token,0,0};

    void sample() {
        int sender=(owner+1)%3;
        if (remaining) sender=owner;
        for (int i=0; i<3; ++i) {
            int up=(i+2)%3;
            Flit in=prev[up], out=dut.ring_out[i];
            check(!__builtin_parityll(out),"parity",i);
            if (i!=sender) {
                bool consume=(kind(in)==2 || kind(in)==3) ? ((in>>33)&63)==unsigned(i)
                               : kind(in)==4 && streams[up].dst==i;
                check(out==(consume ? 0 : in),"one-hop forwarding or ejection",i);
            }
        }
        Flit out=dut.ring_out[sender];
        if (sync>=0) {
            Flit counter=(prev[owner]+1)&mask;
            Flit next=encode((5ULL<<45)|(Flit(sync)<<39)|counter);
            check(out==(sender==sync ? token : next),"sync tour",sender);
            if (sender==sync) sync=-1;
        } else if (remaining) {
            --remaining;
            check(remaining ? kind(out)==4 : out==token,"sender lost token or packet tail",sender);
        } else if (kind(out)==5) {
            sync=sender;
            check(out==encode((5ULL<<45)|(Flit(sender)<<39)|((sync_value+1)&mask)),"sync injection",sender);
        } else if (kind(out)==2 || kind(out)==3) {
            check(((out>>39)&63)==unsigned(sender),"forged source",sender);
            int op=(out>>30)&7;
            remaining=1+((kind(out)==2 ? op==Write : op==Read && !(out&3)) ?
                         1+int((out>>27)&7) : 0);
        } else check(out==token,"missing token",sender);
        owner=sender;

        for (int i=0; i<3; ++i) {
            auto &s=streams[i];
            Flit f=prev[i]=dut.ring_out[i];
            if (s.next<s.count) {
                check(kind(f)==4 && int((f>>42)&7)==s.next && ((f>>32)&1023)==0,
                      "data index, framing or reserved bits",i);
                ++s.next;
            } else if (kind(f)==2 || kind(f)==3) {
                int op=(f>>30)&7;
                bool data=kind(f)==2 ? op==Write : op==Read && !(f&3);
                s={int((f>>39)&63),int((f>>33)&63),0,data ? int((f>>27)&7)+1 : 0};
                check(s.src<3 && s.dst<3 && s.src!=s.dst && op<=Write &&
                      (kind(f)==3 || !(f&3)),"unicast header",i);
            } else check(kind(f)!=4,"extra data",i);
        }
    }
};
