#include "Vring_tb.h"
#include <cstdlib>
#include <iostream>
#include <string>

static void require(bool ok, const char* why) {
    if (!ok) { std::cerr << "FAIL " << why << '\n'; std::exit(1); }
}

int main(int argc, char** argv) {
    Vring_tb d;
    const bool legacy = argc>1 && std::string(argv[1])=="legacy";
    int reads=0, writes=0, ack=0, slow=0, fast=0, admitted=0;
    auto tick=[&]() {
        d.clk=0;
        d.eval();
        if (d.rst_n) {
            for (int i=0;i<3;i++) {
                require(!d.link_fault[i], "link fault");
                if (d.cmd_ready[i] && d.cmd_valid[i]) ++admitted;
                if (d.bmi_wr[i]) {
                    require(i==2 && d.mem_addr[i]==7 && d.mem_sel[i]==1 &&
                            d.mem_wr_data[i]==0xcafebabe, "slow device data");
                    ++writes;
                    if (d.dev_ack[i]) ++ack;
                }
                require(!d.bmi_rd[i] && !d.bmi_wr_node[i], "unexpected access");
                if (d.bmi_rd_node[i]) {
                    require(i==1 && d.bmi_addr_node[i]==0x28, "wrong register");
                    ++reads;
                }
                if (d.rsp_valid[i]) {
                    require(d.rsp_status[i]==0 && i!=2, "bad response");
                    if (i==1) { require(ack==1,"response before ack"); ++slow; }
                    else { require(d.rsp_rdata[i][0]==0x12345678,"wrong readback"); ++fast; }
                }
            }
        }
        bool took[3];
        for(int i=0;i<3;i++) took[i]=d.rst_n && d.cmd_valid[i] && d.cmd_ready[i];
        d.clk=1; d.eval();
        for(int i=0;i<3;i++) if(took[i]) d.cmd_valid[i]=0;
    };
    d.inject=0; d.rst_n=0;
    for(int i=0;i<3;i++) {
        d.vld_reg_addr[i]=d.vld_reg_wr_addr[i]=d.vld_mem_addr[i]=d.vld_mem_wr_addr[i]=1;
        d.cmd_valid[i]=d.dev_ack[i]=d.dev_rsp[i]=d.cmd_len[i]=0;
        d.rsp_ready[i]=1;
        d.bmi_rd_data_node[i]=0x12345678;
    }
    tick(); tick();
    d.rst_n=1;
    d.cmd_valid[1]=1; d.cmd_op[1]=1; d.cmd_dst[1]=2;
    d.cmd_addr[1]=0x1007; d.cmd_wdata[1][0]=0xcafebabe;
    for(int n=0;n<80 && !writes;n++) tick();
    require(writes==1, "slow write not issued");
    d.cmd_valid[0]=1; d.cmd_op[0]=0; d.cmd_dst[0]=1; d.cmd_addr[0]=0x28;
    int latency=0;
    for(int i=1;i<=256;i++) {
        tick();
        require(writes==i+1 && !slow, "device command dropped");
        if (fast && !latency) latency=i;
    }
    std::cout<<"stalled=256 fast_done="<<fast<<" fast_latency="<<latency<<" admitted="<<admitted<<'\n';
    require(fast==(legacy?0:1), "slow-target isolation");
    d.dev_ack[2]=1;
    for(int n=0;n<200;n++) tick();
    require(reads==1 && ack==1 && slow==1 && fast==1 && admitted==2,"loss or duplication");
    std::cout<<"PASS drained two distinct operations exactly once\n";
}
