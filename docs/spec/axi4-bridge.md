# 一从两主 AXI4 转接桥

系统集成使用 [axi4_ring_dma](../../rtl/axi4/axi4_ring_dma.sv)。编译[文件清单](../../rtl/axi4/axi4_ring_dma.f)中的模块，例化一个顶层。原有 [axi_ring_dma](../../rtl/axi_dma/axi_ring_dma.sv) 作为内部 `core`，已接好 CPU、DMA IN、DMA OUT。单独使用旧顶层的系统仍保留 AXI4-Lite 接口。

```mermaid
flowchart LR
    CPU -->|s_axi| S[axi4_ring_slave]
    S -->|单字读写| C[节点 0]
    DDR -->|m0_axi 读| D[共享读引擎]
    D -->|数据或描述符| I[节点 1 DMA IN]
    D -->|描述符| O[节点 2 DMA OUT]
    O -->|m1_axi 写| DDR
    C --> I --> O -->|ring_out| N[业务节点]
    N -->|ring_in| C
```

在项目根运行以下命令检查集成入口。

```bash
verilator --lint-only --top-module axi4_ring_dma -f rtl/axi4/axi4_ring_dma.f
```

## 接线和寻址

- 所有端口共用 `clk`。在上升沿采样 VALID 和 READY，同时有效才传输。低有效同步复位 `rst_n` 至少覆盖一个上升沿，复位沿后撤销未完成请求和应答。总线对端也必须取消旧应答。复位不回滚已提交的外设写。
- `NODES` 为编号范围，4 至 63，默认 5。桥内固定 0、1、2。把后续节点按 49 位链路串到 `ring_out` 与 `ring_in` 之间，统一编号范围和复位。汇总 `link_fault` 及所有业务节点故障。`irq[0]` 对应 IN，`irq[1]` 对应 OUT。
- `s_axi_*` 为 32 位数据、33 位局部字节地址。互连负责减去系统基址。偏移为 `(node << 27) + (word << 2)`，每个节点相隔 128 MiB。节点内前 4096 字为寄存器，后续字为 Memory。DMA IN 基址为 `0x0800_0000`，OUT 为 `0x1000_0000`，节点 3 的第一个 Memory 字位于 `0x1800_4000`。编号无效或未实现的目标按环网错误处理。无需为未用编号映射实际存储。
- `ID_WIDTH` 支持 1 至 16，默认 4。CPU 读、写各允许一个在途突发，分别回传 RID 和 BID。可同时接收 AR、AW、W。第一拍 W 可比 AW 早到。未收齐一半写请求或 B 受阻时，读仍能推进。R 受阻时，写仍能推进。同一方向在 B 或最后一拍 R 握手后的下一上升沿起接受新事务。
- `m0_axi_*` 仅实现 AR/R，取 IN 数据和两个通道的描述符。`m1_axi_*` 仅实现 AW/W/B，写 OUT 数据。两口均为 64 位地址、32 位数据、最多 8 拍 INCR，每口最多一个未完成突发。发出 ID 和其他地址侧带均为 0。返回 ID 非零时按相应 DDR 读写错误处理。接完整双向端口的互连时，集成方应固定未使用方向，禁止发出事务。
- 从口接受 AxLOCK、AxCACHE、AxPROT、AxQOS、AxREGION。没有独占监视器，锁定请求按普通访问处理，从不返回 EXOKAY。其余侧带不改变路由、权限或调度。系统若需访问隔离，由上游互连实施。没有 USER 扩展。

## 从 AXI4 突发到环网

具体行为以本节为准。突发长度、回绕和 4 KiB 边界依据 [Arm IHI 0022H §A3.4.1](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/IHI0022H_amba_axi_protocol_spec.pdf?hash=6325311012DDADF238C35A6C0FD734E520754F82&la=en&revision=71bd7c57-2ed7-487b-bc3e-68c4ab56fa5f#page=48)。本桥服务的环网端点只提供 32 位整字操作。

| 条件 | 可观察行为 |
| --- | --- |
| 4 字节对齐，AxSIZE 为 2 | 按 AxLEN 加一确定拍数。每个需执行的数据拍产生一次独立的 CPU 字访问 |
| FIXED | 1 至 16 拍，重复访问同一个地址。读清或触发型寄存器会重复产生副作用 |
| INCR | 1 至 256 拍，地址每拍增加 4。跨 4 KiB 的请求整体拒绝，调用方应提前分段 |
| WRAP | 2、4、8、16 拍。按拍数乘 4 得到窗口字节数。窗口按自身大小对齐，到末端后回到窗口起点 |
| 非法地址属性、保留突发类型、窄传输、未对齐 | 不发下游访问。读返回约定拍数的零和 SLVERR，写收完约定拍数后返回一次 SLVERR |
| WSTRB 为 0 或 0xF | 全零跳过该拍且继续推进地址。全有效执行整字写。其余掩码报 SLVERR，避免对带副作用寄存器做读改写 |
| 写目标错误、部分掩码、WLAST 与 AWLEN 不一致 | 保留已成功写入的前缀。可在本地判断错误时不发该拍，其余数据只接收、不下发。按 AWLEN 收齐后只返回一次 SLVERR。若上游少发数据，需系统复位恢复 |
| 目标读错误 | 该拍返回零和 SLVERR。下一拍继续访问。上一拍 R 未被取走时不提前读下一个字 |

读写两个方向独立仲裁，跨方向和跨 DMA 源没有全局顺序。软件需等写响应再发依赖该值的读。写启动寄存器成功只说明启动写已生效。搬运完成以 STATUS 或 IRQ 为准。同一慢目标仍可能阻塞后续操作。设备超时、描述符、首错停止、缓存同步与复位条件沿用[双通道 DMA 规格](axi-dma.md)。

[寄存器文件和后门](../../ral/README.md)给出 RALF、UVM 和 SV 调用方法。[验证后端](../../verification/axi4/README.md)给出从 CPU、DDR 和业务节点三侧发起或检查访问的方法。
