# 用 VCS 跑通 AXI4、业务节点和双向 DMA

在 Linux 上准备 Bash、GNU Make 和已授权的 VCS（实测 W-2024.09-SP1）。确认当前终端能调用 vcs。仿真使用纯 SystemVerilog，无需 UVM、UVMF、AMBA VIP 或外部存储器。以下命令从仓库或独立 IP 包根目录执行。

```bash
make -C examples/vcs sim
```

成功时 make 返回 0，运行日志含五个用例各自的 PASS 和以下汇总行。

```text
PASS ring_bus TEST=all
```

## 单独运行和修改用例

```bash
make -C examples/vcs sim TEST=dma_list SEED=42
```

| TEST | 输入与检查 |
| --- | --- |
| register_rw | CPU 在节点 3 字 5 写入并读回 55 |
| memory_rw | CPU 在字 4096、4097 写入并读回 11、22，设备每字等待两拍 |
| dma_in | 从系统存储器字节地址 0x1000 搬入 8 字节，CPU 回读 31、32 |
| dma_out | CPU 写入 41、42，DMA 搬出 8 字节，检查 0x2000、0x2004 |
| dma_list | 从 0x3000 取两个 16 字节 IN 描述符，各搬 4 字节，检查 INDEX=1、PROGRESS=4 和读回值 51、52 |

在 [tb_top.sv](tb_top.sv) 中修改 run_case。默认 all 共用一次复位，单例也可独立执行。SEED 控制总线等待的随机化。CPU 使用 32 位单拍访问，DMA 用例依次运行，不测试双通道同时启动。需要并发、故障注入或 UVM 时见[用户验证指南](../../docs/user/verify.md)。

[编译清单](../../verification/dv/example/host.f)引入生产 RTL、[桥和节点 3](../../verification/axi4/axi4_tb.sv)、[设备模型](../../verification/uvmf/rb_io.sv)和[AXI 驱动](../../verification/uvmf/rb_bfm.svh)。RB_UVMF 宏在这里选择测试引脚连接。CPU 经 S 口访问节点，M0 读取载荷及描述符，M1 写回数据。io.ddr 按字节地址索引，io.device 按节点字地址索引。默认 8 GiB 窗口下节点 3 基址为 0x18000000，字 4096 对应 0x18004000。

## 查看波形

```bash
make -C examples/vcs vcd TEST=memory_rw
make -C examples/vcs fsdb TEST=dma_list
make -C examples/vcs wave TEST=dma_out
```

vcd 仅需 VCS。fsdb 和 wave 另需配置 VERDI_HOME 及匹配的 VCS PLI。wave 会重新仿真并用 Verdi 打开 FSDB，需要图形桌面。波形在 examples/vcs/build/ring.vcd 或 ring.fsdb。沿 tb_top.fixture 查看 s_axi_*、m0_axi_*、m1_axi_*、mem_wr 和 ack，再进入 dut 查看桥内状态。

先看 build/compile.log 和 build/run.log。若出现超时，检查最后一次地址握手、设备 ack 和 DMA 状态。若出现数据不符，先核对地址单位和描述符顺序。每次运行会覆盖日志，请在重跑前另存。用以下命令清除编译和波形产物，再进行 IP/DV 文件清单验配。

```bash
make -C examples/vcs clean
```

## 接入 AXI VIP

只检查协议时，将 VIP 配成被动监视器，保留原有驱动。若由 VIP 主动产生请求或应答，须停用对应的引脚驱动。三个接口共用 `clk` 和 `rst_n`。

| ring_bus 端口 | SVT 示例连接 | 职责 |
| --- | --- | --- |
| `s_axi_*` | `master_if[0]` | 模拟 CPU，读写节点并配置 DMA |
| `m0_axi_*` | `slave_if[0]` | 返回 DMA IN 数据及两个方向的描述符 |
| `m1_axi_*` | `slave_if[1]` | 接收 DMA OUT 数据并返回写响应 |

两个从端与测试用例的预装和读回应共享同一份存储。使用现成的 Synopsys AMBA SVT 示例时，切换到完整仓库或同版 DV 包根目录。配置 VCS、UVM 1.2、UVMF_HOME、DESIGNWARE_HOME 和 VIP 授权后运行以下命令。

```bash
RING_VIP_VERSION=Y-2026.03 bash verification/dv/run.sh svt
```

此入口使用独立的 UVMF 顶层。接线见 `verification/uvmf/rb_links.svh`，环境配置见 DV 包的 `verification/dv/README.md`。仅有 IP 包时仍可运行上面的纯 SV 示例。
