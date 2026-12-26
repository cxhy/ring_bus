# 将 AXI4 桥接入 SoC

先按[示例清单](../../integration/example.json)接通一个业务节点，再替换为平台的拓扑、地址范围和设备应答逻辑。下图与[接线示例 consumer.sv](../../verification/ip_review/integration/consumer.sv)一致。图中 AXI 箭头指向接收请求的一方。环线箭头表示实际连接方向。

```text
                      axi4_ring_dma
                  +---------------------+
CPU  -- s_axi_* ->|                     |-- m0_axi_* (AR/R)   --> DDR
                  |                     |-- m1_axi_* (AW/W/B) --> DDR
                  |   0 --> 1 --> 2     |                    node_biu
                  |   ^           |     |                  +-----------+
                  |   |           +-----|-- ring_out ----->| ring_in   |
                  |   |                 |                  |    ID=4   |-- Memory
                  |   +-----------------|<- ring_in -------| ring_out  |
                  +---------------------+                  +-----------+
```

## 1. 选定顶层和平台参数

使用 [axi4_ring_dma](../../rtl/axi4/axi4_ring_dma.sv) 连接 AXI4。内部的 `axi_ring_dma` 只有 AXI4-Lite 从口。以 IP 根目录为工作目录，按[核心文件清单](../../rtl/axi4/axi4_ring_dma.f)顺序编译。平台外壳、复位控制器和 DDR 路由器需要另行编译。

以下命令用 Verilator 检查默认顶层，用 Python 3.10 或更新版本检查默认窗口的示例清单。

<!-- check: integrate -->
```bash
set -e
verilator --lint-only --top-module axi4_ring_dma -f rtl/axi4/axi4_ring_dma.f
python3 integration/check.py integration/example.json
```

两条命令都应返回 0。清单检查应打印 `PASS integration/example.json NODES=5 ID_WIDTH=4`。Lint 不能验证实际串环顺序，也不会执行所有仿真启动时的参数检查。

根据 CPU 窗口选择配置方式。

- **默认 8 GiB 窗口**。省略 `DEVICES`。把示例清单复制到平台工程，按下表修改，再用 [check.py](../../integration/check.py) 检查副本。给检查命令分别加 `--sv config.svh` 和 `--c soc.h`，从同一份副本生成两套常量。任一次失败都要停止构建，避免使用旧文件。
- **显式指定容量**。按[容量与选页](capacity.md)填写 `WINDOW_BYTES` 和 `DEVICES`。用[实例导出工具](../../integration/capacity/README.md)的 `--platform` 核对平台清单。[board.sv](../../integration/capacity/board.sv) 只展示参数，端口留给平台连接。

| 清单字段 | 填写方法 |
| --- | --- |
| `NODES`、`ID_WIDTH` | 与桥参数相同。前者是节点编号上界，不含上界。后者是 AXI 事务 ID 位宽 |
| `devices` | 按接线顺序列出实际业务节点的 `id` 和 `DEV_TIMEOUT_CYCLES`。示例只有节点 4，超时关闭 |
| `cpu_base`、`cpu_addr_bits` | 填系统字节基址和局部地址位宽。基址按 4 KiB 对齐，整个窗口必须落在 64 位地址范围内 |
| `m0`、`m1` | 各填 DDR 首字节与末字节的十六进制字符串，包含两端，覆盖完整的字。两口可以共用 DDR 区间，均不得与 CPU 窗口重叠 |
| `waits_for` | 逐项填写应答、互连、DDR 和复位清除的依赖。只有能独立完成的事件才填空数组 |

若出现 `wait cycle`，沿报出的顺序查等待条件。例如 `ack.4` 等待 `csr.4` 时，当前 Memory 访问占住队首，后面的寄存器访问无法执行。让设备独立完成当前访问并应答。对照[等待关系说明](../../verification/integration/policy/README.md)补齐共享资源。工具无法发现清单中遗漏的依赖。

## 2. 闭合环线并接入业务设备

1. 给桥和所有业务节点接同一根 `clk` 和同步低有效的 `rst_n`。禁止局部停钟或单独复位某个节点。
2. 统一设置 `NODES`。桥已包含 0、1、2。给业务节点分配从 3 到 `NODES-1` 的唯一 ID，按 ID 递增串接。允许跳号。示例的 `NODES=5`，实际环路为 `0 → 1 → 2 → 4 → 0`。
3. 将桥的 `ring_out` 接到第一个业务节点的 `ring_in`。逐个连接后，把末节点的 `ring_out` 接回桥的 `ring_in`。每跳传送完整的 49 位。缺号处直接连到下一节点，不插空节点或额外寄存级。
4. 依据[节点接入](node.md)连接权限、设备数据和完成信号。只作目标时，拉低 `cmd_valid`，命令字段接零，拉高 `rsp_ready`。示例只允许 `mem_sel=1` 且 `mem_addr<8` 的 Memory 读写，关闭了全部寄存器权限。
5. 将桥的 `link_fault` 与所有外部节点的 `link_fault` 做逻辑或，送到环外监控和复位管理逻辑。将 `irq[0]` 接 IN 中断，`irq[1]` 接 OUT 中断。保留一条在 CPU 访问环网受阻时仍能工作的恢复路径。

## 3. 连接 CPU 窗口

在系统互连中，用完整系统地址判断 AR 和 AW 是否命中。命中后减去 `cpu_base`，把全部局部地址位送给桥。窗口外请求由互连处理，不能先截去高位再译码。检查地址重映射和所有别名。

默认保留 33 位。若只保留 32 位，节点 62 会被误选为节点 30。示例窗口及典型访问如下，地址单位均为字节。

| 位置 | 系统地址 | 桥内偏移 |
| --- | --- | --- |
| 窗口首字节 | `0x8_0000_0000` | `0x0` |
| IN 的 `STATUS` | `0x8_0800_0004` | `0x0800_0004` |
| OUT 的 `STATUS` | `0x8_1000_0004` | `0x1000_0004` |
| 节点 4 首个 Memory 字 | `0x8_2000_4000` | `0x2000_4000` |
| 窗口末字节 | `0x9_ffff_ffff` | `0x1_ffff_ffff` |

地址落在窗口内只表示请求送到桥。能否访问还取决于节点、容量、对齐和读写权限。系统互连负责访问控制。

AW 和 W 可以分开到达。互连要保存写地址对应的路由，直到该突发的写数据收齐。W 提前到达时先暂存或反压。示例主机只发单拍访问，整笔访问保持地址不变。生产互连还需处理地址改变、窗口未命中时的错误响应和[突发限制](interfaces.md)。

## 4. 连接两个 DDR 主口

将 M0 的 AR、R 接到 DDR 读通路。授权范围要覆盖 IN 数据和两个通道的描述符。将 M1 的 AW、W、B 接到 DDR 写通路，授权范围要覆盖 OUT 目的区。完整双向 AXI 端口中未用方向的请求 VALID 固定为低。

用互连检查每个突发的完整范围，禁止把 DDR 请求转回 CPU 窗口。若采用包内的 [ring_dma_route](../../integration/ring_dma_route.sv)，按下列方式接线。

1. 设置 `M0_FIRST`、`M0_LAST`、`M1_FIRST`、`M1_LAST`。默认参数关闭两个窗口。
2. 把 M0 的读握手和响应接到 `ar*`、`r*`，把 M1 的写握手和响应接到 `aw*`、`w*`、`b*`。把 `d_*` 接到 DDR 侧。禁止绕过模块另接 VALID。
3. 直接向 DDR 传递地址、长度、尺寸、突发类型、ID、侧带、写数据、选通和 WLAST。同时把地址、长度和 WLAST 送给路由器。路由器没有 ID 端口。平台须把有效 DDR 响应的 ID 传回桥，并给本地拒绝响应配上 ID 0。
4. 把这段逻辑放在互连内部。它有地址到 READY、AWVALID 到 WREADY 的组合路径。若要将端口独立引出，使用寄存切片或有寄存边界的互连，并重新检查时序。

路由器对越界读返回规定拍数的零和 `DECERR`，对越界写收至 WLAST 后返回一次 `DECERR`。此前的突发可能已经生效。软件仍需预检整张描述符表和每项传输范围。

## 5. 在同一轮复位中清除旧事务

使用 [ring_reset](../../integration/ring_reset.sv) 或等效逻辑。上电即隔离新请求。运行中复位也要先阻止新业务。四路清除逻辑必须能在全环复位期间独立运行。

| `clear_ack` 位 | 拉高前必须清除或隔离的内容 |
| --- | --- |
| 0 | CPU 和互连中分开的 AW、W，以及未取走的 R、B |
| 1 | M0 所有旧 R 拍，包括描述符 |
| 2 | M1 未完成写和旧 B |
| 3 | 所有业务设备的在途访问和迟到的 `dev_ack` |

1. 将 `reset_req` 拉高至少一个 `clk` 上升沿。若在 E 沿采到请求，控制器在 E 沿后拉低 `rst_n` 和 `clear_req`。E 沿仍可能提交旧写。桥和节点从 E+1 沿开始复位。
2. 撤回 `reset_req`。控制器采到 `clear_ack=0` 后拉高 `clear_req`。各端完成本轮清除后拉高对应确认位并保持。
3. 控制器采到 `clear_ack=0xf` 后撤回 `clear_req`。各端撤回确认。控制器再次采到四位全低后拉高 `rst_n`，桥和节点从下一上升沿运行。

多个设备共用第 3 位时，等全部确认后才拉高，等全部撤回后才拉低。禁止用请求直接回接确认。若复位重入，按[清除握手说明](../../verification/integration/reset/README.md)取消旧确认，重新开始。无法保证旧应答已隔离时，保持复位。

## 6. 在平台上逐项验收

先复核[主机示例](../../verification/ip_review/integration/host.cpp)的地址与返回值，再在实际互连上检查下表。示例的 DDR 应答器只支持指定访问，不能直接替代平台存储器。

| 检查 | 预期现象 | 异常时先查 |
| --- | --- | --- |
| 复位后读取两组 `STATUS` | `OKAY` 且数据为零 | `rst_n` 是否已释放，环路是否闭合，是否用了当前窗口的 DMA 基址 |
| 用 IN 搬入 32 字节，再用 CPU 读节点 4 | 示例首字为 `0x8765_4321`，后续 7 字与源数据一致。再读第 9 字返回零和 `SLVERR` | 区分字地址与字节偏移，检查 `vld_mem_addr` 和 `dev_ack` |
| 用 OUT 将同一块写回 DDR | M1 发送 8 拍并收到成功 B 响应。列表模式还会看到 M0 读描述符 | 无 AW 时先检查描述符读和环网读。W 已结束仍忙时检查 AW 和 B 握手 |
| 向窗口外发起请求 | CPU 未命中不进入桥。拒绝的 DMA 突发不在 DDR 握手 | 检查高位截断、整个突发的末字节和地址别名 |
| 暂停 R 或 B 后请求复位 | 清除前保持复位，重新启动后不会收到旧响应 | 分别检查四路确认和平台残留事务，按[故障恢复](recovery.md)核对已提交的数据 |

按[端口清单](../../verification/ip_review/lab/ports.tsv)和[约束模板](../../verification/ip_review/lab/constraints.tcl)提供目标时钟周期、不确定度和各组输入输出的最小及最大延迟。同步复位也要约束。另行验证平台的缓存一致性、并发访问和停钟策略。

[核心概念](concepts.md)解释传输顺序。[验证指南](verify.md)列出可执行检查。[返回手册首页](README.md)
