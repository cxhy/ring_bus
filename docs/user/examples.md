# 选择一个可以改的参考实例

以下例子各自编译运行。按你要替换的部分选一个起点，先保留原始输入和输出，另建工作副本做改动。

| 起点 | 实际接线和模型 | 适合替换的部分 |
| --- | --- | --- |
| [第一次仿真](start.md) | [axi4_tb](../../verification/axi4/axi4_tb.sv) 接桥和节点 3，编号上界 5。[C++ 模型](../../verification/axi4/bus.hpp)提供 CPU、目标和 DDR | 改 [example.cpp](../../verification/axi4/example.cpp) 中的操作和期望值 |
| [VCS 系统示例](../../examples/vcs/README.md) | 纯 SystemVerilog 驱动真实 AXI4 桥、双 DMA 和节点 3 | 修改用例、观察 VCD 或 FSDB，无需 UVM |
| [业务设备](node.md) | [tb.sv](../../examples/node/tb.sv) 用编号 0 和 3 的两个 BIU 构成小环，编号上界 4，无 AXI 桥 | 保留节点接口，替换 [device.sv](../../examples/node/device.sv)，定义自己的权限、延迟和复位值 |
| [默认窗口 SoC](integrate.md) | [consumer.sv](../../verification/ip_review/integration/consumer.sv) 将桥接到一个业务节点。[host.cpp](../../verification/ip_review/integration/host.cpp) 驱动 CPU 和 DDR，基准目标是 4 | 参照连线替换 CPU、DDR 和设备。同步更新[平台清单](../../integration/example.json) |
| [容量导出](capacity.md) | [board.sv](../../integration/capacity/board.sv) 只展开 ID 4、7 的配置，未接端口。分页仿真另用节点 3 | 换为真实的实例路径和平台输入，重新导出整组文件 |
| [列表故障恢复](recovery.md#节点-3-的列表补写) | [recover.cpp](../../examples/dma/recover.cpp) 在首仿环境借助 RAM 模型注入第三字失败 | 改注错位置，同时独立检查写次数、读回范围和修复后的数据 |

## 第一次修改设备

在工作副本把节点例子的寄存器从物理字 5 搬到 6。修改 `device.sv` 的译码和 `tb.sv` 发出的对应读写请求，保留原来的期望值。增加一次对旧地址的拒绝检查。只改译码就运行时，原来要求成功的请求应先失败。同步更新请求后，再检查 [五个采样沿](node.md) 和复位后的数据。

## 复用到实际芯片

1. 从[编译清单](../../rtl/axi4/axi4_ring_dma.f)取生产 RTL，另加平台外壳和业务设备。测试顶层、C++ 主机和延迟激励留在验证环境。
2. 固定实际拓扑、平台基址和 DDR 可达范围。用同一地址在 CPU、节点和 DDR 三处核对。更换映射后同步[软件](software.md)及 [DV 配置](verify.md)。
3. 将数据改成每字不同的模式，加入空洞、边界和设备延迟。把最后一次确认成功的写、首个失败响应和复位后的第一次请求记录在同一时序中。按[故障恢复](recovery.md)检查可安全释放的资源。

## 复验手册

在可信的 IP 根目录执行 `python3 tools/user_manual.py`，静态核对相对链接、示例参数、DMA 寄存器表和默认 RALF。加 `--run` 会用 Bash 执行手册中的首仿、预检、节点、驱动、分页仿真和 DMA 命令，并编译检查软件及 DMA 页的 C11 片段。另加 `--export` 或单独用此选项可运行需要 uv 的实例导出与 C11 示例。日志与构建目录放在包外。
