# AXI4 集成回归

从[新顶层](../../docs/spec/axi4-bridge.md)接入。运行 `bash verification/axi4/check.sh` 可依次执行文件清单 lint、独立前端、三种 ID 位宽的集成测试、调用示例、[RALF 和 SV 后门](../../ral/README.md)、WRAP 反例以及综合网表回归。需要 Verilator 5.052、G++、Make、uv、Python 3.12 和 Tcl 8.6。综合脚本通过 uv 取得 Python 3.13 和 YoWASP Yosys 0.72。VCS 和 UVM 另用 `bash verification/ral/vcs.sh`。

```bash
SEED="$(seq -s' ' 1 128)" bash verification/axi4/check.sh
```

`SEED` 作用于 1、4、16 位 ID 的 RTL 集成测试。独立前端用例固定扫描 4 种 BURST 编码、256 种 LEN 编码及 5 个最高页起始地址，逐拍检查 5120 组并发读写，并在 Lite AW 或 W 先完成后复位。负例在临时副本改错 WRAP 地址，要求出现指定的访问地址不匹配，然后输出 PASS。综合网表固定为 `NODES=5`、`ID_WIDTH=4`，种子 1 至 5，业务节点仍用 RTL。

示例逐拍核对两拍 INCR 的 RRESP 和 RDATA。第二个负例在临时桥副本中翻转首拍数据的最低位。即使第二拍正确，示例也必须报出首拍实际值 `0xb` 和期望值 `0xa`。运行 `bash verification/axi4/negative.sh` 可以单独复验两种故障。

## 仅运行环网联调

在项目根目录运行以下命令。脚本从 PATH 查找 Verilator，可用 `VERILATOR` 指定其他可执行文件。实测版本为 5.052，默认跑种子 301、302、303。默认仿真和综合读取[同一份清单](../../rtl/axi4/axi4_ring_dma.f)。可选的第一个参数只替换桥目录，供故障注入和固定参数的单文件综合网表使用。

```bash
bash verification/axi4/run.sh
SEED="1 2 3" ID_WIDTH=16 bash verification/axi4/run.sh rtl/axi4
```

`axi4_tb` 把桥内节点 0、1、2 和真实 `node_biu` 节点 3 接成闭环。编号空间为 5，故意不接节点 4。测试在上升沿采样握手，比较目标设备、DDR 逐字访问记录和 AXI 返回值。等待上限用于定位仿真卡死。二态仿真和有限随机停顿无法证明四态行为或无界进展。

## 在 C++ 用例中调用总线

[example.cpp](example.cpp) 演示单字寄存器读写、两拍 INCR、DDR 数据预置和 DMA 搬入。运行下列命令即可调用。自建用例将 TEST_CPP 换成自己的源文件绝对路径。地址均为字节地址，`ring(node, word)` 将节点号和字地址转换为 CPU 地址。突发长度按实际拍数填写。

```bash
TEST_CPP="$PWD/verification/axi4/example.cpp" SEED=1 bash verification/axi4/run.sh
```

- `read_reg` 和 `write_reg` 断言响应为 OKAY。需要自行检查错误时用 `read_burst` 或 `write_burst`。
- `start_read` 和 `start_write` 各容纳一笔突发。调用 `tick()` 推进时钟，直至 `reading` 和 `writing` 清零。用 `replies` 和 `bresp` 检查结果。
- `target` 与 `ddr` 各自提供 `peek`、`poke`。直接访问不推进时钟，也不写入 `log`。未写地址读零。复位保留模拟存储与访问记录。
- `regression.cpp` 包含 FIXED、INCR、WRAP、非法请求、独立停顿、同步复位、双向 DMA、IN 描述符和 DDR 返回 ID 错误用例。DMA 编程接口见 [ring_dma.h](../../sw/ring_dma.h)。
