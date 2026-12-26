# 从 testcase 或 virtual sequence 调用 ring_bus

在工程根目录编译 UVM 和 `-f verification/dv/api.f`，导入 `uvm_pkg::*` 和 `ring_dv_pkg::*`。每个 DUT 只建一个 `ring_api api = new(cfg)`，把同一对象传给 testcase 和 virtual sequencer。API 无需查找实例路径、登记全局配置或继承指定 test。使用完整环境时直接传递环境已有的 API。

以下任务以 4 字节为例。调用方保证业务节点 3 的 Memory 字地址 4096 有效，`src` 落在 M0 窗口。示例把任何异常当作测试失败，故障用例的处理见下文。

```systemverilog
task automatic load_word(ring_api api, ring_addr src);
    ring_job job = '{src, 3, 4096, 4};
    ring_result result;
    ring_status rc;
    ring_word got[] = new[1];

    api.ddr_write(src, 32'h2345_6789, rc);
    if (rc != RB_OK) $fatal(1, "DDR preload %s", rc.name());
    api.dma_in(job, 256, result, rc);
    if (rc != RB_OK) $fatal(1, "DMA IN %s code=%h", rc.name(), result.code);
    api.irq_clear(RB_IN, rc);
    if (rc != RB_OK) $fatal(1, "IRQ clear %s", rc.name());
    api.mem_read(3, 4096, got, rc);
    if (rc != RB_OK || got[0] !== 32'h2345_6789)
        $fatal(1, "node read %s data=%h", rc.name(), got[0]);
endtask
```

## 配置与回调

参考 [ring_types.svh](ring_types.svh)。配置完成后检查 `cfg.valid()`，仿真期间保持配置和回调句柄不变。

| 配置项 | 上层提供的资源或约束 |
| --- | --- |
| `mode` | 默认 `UVM_PASSIVE`，此时 `cpu`、`mem` 留空，观测走上层 monitor。使用 API 发起访问时设为 `UVM_ACTIVE`。 |
| `nodes`、`targets` | `nodes` 为 4 至 63，位图仅置位已接入并允许访问的业务节点 3 至 `nodes-1`。使用显式容量表时，只能选表中有容量的节点。节点内部权限、空洞和读写副作用由调用方确认。 |
| `window_bytes` | CPU 窗口大小，取 1 MiB 至 8 GiB 的二次幂，默认 8 GiB。 |
| `capacity_bytes` | `bit [63:0][27:0]`，按物理节点号索引。每个业务节点的容量含前 16 KiB 寄存器区，取 16 KiB 至 128 MiB 的二次幂。未列节点填零。默认全零表只适用于默认窗口，此时每个目标按 128 MiB 预检。 |
| `base` | 4 KiB 对齐的 64 位 CPU 系统字节基址，整个 `window_bytes` 区间不能回绕。CPU 回调收到的地址已含基址。驱动局部从口前先确认命中，再减基址。 |
| `m0_first..m0_last`、`m1_first..m1_last` | 两个 DDR 系统字节地址闭区间，首地址低两位为 0，末地址低两位为 3。分别供 M0 读和 M1 写，可重合，均须避开 CPU 窗口。上层负责额外的地址翻译和别名。 |
| `cpu` | 实现 `ring_cpu.access`，或传入 `ring_seq_cpu cpu = new(seqr, signals)` 复用 `uvm_sequencer #(ring_bus_item)`。driver 在发出访问前检查 `req.canceled()`。过期返回 `RB_RESET`，禁止驱动。driver 在原 item 填入 `status` 和读数据后再 `item_done()`。使用其他 VIP 时在回调中调用其 sequence。 |
| `mem` | 实现 `ring_memory.access`，接到与 DUT 共享的唯一 DDR 存储。留空仍可访问节点及执行单任务 DMA，此时由上层准备和核对 DDR。 |
| `signals` | 实现 `ring_state`。返回同步复位状态 `in_reset()`、复位代数 `epoch()` 以及稳定的 `irq()[1:0]`，IN 对应 bit 0，OUT 对应 bit 1。 |

两种 `access(wr, addr, data, status)` 都阻塞到单个 32 位字访问完成，`wr=1` 写，读通过 `inout data` 回填。DDR 地址直接传递。写成功返回前需要保证对应内容已对 DMA 可见。CPU 成功须有 OKAY 响应。适配器返回 `RB_OK`、`RB_BUS_ERROR` 或 `RB_RESET`，读数据含 X/Z 也按错误处理。地址、方向和计数均为二态类型，采样四态输入时应在转换前查 X/Z。

## 对接实例容量

将实例导出的 `rb_capacity.svh` 放入主机的 include 搜索路径。在导入 `ring_dv_pkg::*` 的主机包中包含该文件。下例允许访问节点 4 和 7。平台另行设置基址、DDR 范围、回调和模式。

```systemverilog
`include "rb_capacity.svh"
function automatic void configure_board(ring_config cfg);
    apply_ring_capacity(cfg);  // nodes, window_bytes, capacity_bytes
    cfg.targets = 64'h90;
endfunction
```

CPU、DMA 直接任务和列表都用节点内的物理字地址 `first`。API 先检查整段范围。越界返回 `RB_INVALID`，不访问总线或写表。DMA 目标字段保留原物理字地址。IN、OUT 寄存器组分别位于槽 1、2，槽宽 `T = window_bytes / 64`，节点槽起点为 `B = base + node*T`。

CPU 访问节点时，令 `x = 4*first`、`H = T/2`。容量不超过 T 时，整段直映到 `B+x`。容量超过 T 时，窗口至少为 2 MiB。前 H 字节仍直映。其余每个字先向 `base + 4*node` 写入页号 `x/H` 的整数部分，等写响应成功后再访问 `B + H + x%H`。同一把 CPU 锁覆盖选页和该字的数据响应。选页失败或跨复位时停止本次调用。API 不缓存页号。其他 CPU 或 RAL 调用方须与 API 协调，避免在这两次访问之间切页。

## 调用表

以下均为阻塞任务，末参 `rc` 为 `output ring_status`，`result` 为 `output ring_result`。方向 `dir` 取 `RB_IN` 或 `RB_OUT`。所有长度和索引参数使用 `int unsigned`，`ring_addr` 是 64 位系统字节地址，`ring_word` 是 32 位数据。

| 调用 | 行为 |
| --- | --- |
| `reg_write(node,first,data,rc)`、`reg_read(node,first,data,rc)` | 业务节点单字访问，`first` 为 0 至 4095 的环网字地址。写输入、读输出 `ring_word`。 |
| `mem_write(node,first,data,rc)`、`mem_read(node,first,data,rc)` | `first` 从 4096 起，末字小于 2²⁵。按地址递增逐字访问。写输入非空数组，读传入预分配的 `inout ring_word data[]`，数组长度决定字数。 |
| `ddr_write(addr,data,rc)`、`ddr_read(addr,data,rc)` | 通过 `mem` 直接写 M0 窗口或读 M0/M1 窗口。单个对齐字，写输入、读输出。 |
| `start(dir,job,rc)`、`list_start(dir,desc,jobs,rc)` | 预检、检查通道空闲及无待处理中断、按需写表、置 IRQ_EN、配置并启动。成功仅表示提交完成。 |
| `wait_done(dir,polls,result,rc)` | 最多轮询 `polls` 次 STATUS，要求 `polls>0`。读到终态后采集结果并检查中断。 |
| `dma_in(job,polls,result,rc)`、`dma_out(job,polls,result,rc)`、`dma_list(dir,desc,jobs,polls,result,rc)` | 合并启动与等待，仍需单独清中断。 |
| `snapshot(dir,result,rc)` | 只读 DMA 状态。忙时返回 `RB_BUSY`，空闲时顺序采集各字段。不会接管通道或授权清中断。 |
| `irq_check(dir,expected,rc)` | 立即按位比较 IRQ 引脚与期望值 `bit expected`，不等待跳变。 |
| `irq_clear(dir,rc)` | 等待完成且终态检查通过后写 1 清 IRQ_STATUS，回读零并检查引脚为低，再归还通道。 |

`ring_job` 含 `ddr`、`node`、`first` 和字节数 `bytes`。地址和非零长度按 4 字节对齐，寄存器只能搬 4 字节。IN 从 M0 读到节点，OUT 从节点写向 M1。列表的 `jobs[]` 含 1 至 65535 项，`desc` 为 M0 内 16 字节对齐的表首地址。两个方向都通过 M0 取表。API 在首次访问前检查所有项、末地址和表区间，随后每项写四个小端字，依次为 DDR 地址低 32 位、高 32 位、`(node << 25) | first` 和 `bytes`。由于调用本身会写表，表与本列表数据区重叠也会被拒绝，含 IN。

## 返回值与恢复

| 返回值 | 调用方动作 |
| --- | --- |
| `RB_OK` | 按调用表判断已完成的阶段。等待成功后保存结果并清中断。 |
| `RB_INVALID`、`RB_PASSIVE` | 检查参数、配置、缺失的 DDR 模型或模式。未发起访问。 |
| `RB_BUSY` | 同向操作竞争、通道已占用、硬件忙、有遗留中断或表区间冲突。由原调用方继续处理。 |
| `RB_TIMEOUT` | STATUS 在轮询次数内始终忙。通道仍归本次提交，可继续 `wait_done`。 |
| `RB_DMA_ERROR` | 硬件上报失败且终态检查通过。先保存错误信息，再调用 `irq_clear`。此前已产生的写入仍有效。 |
| `RB_BUS_ERROR` | 回调错误、未知读值、状态、进度或 IRQ 不一致。等待阶段可再次只读采样。配置写或清中断结果不确定时保留通道，等待系统复位。 |
| `RB_BLOCKED` | 当前阶段不允许该动作。例如清中断过早、重复等待已采集的事件、写响应不确定后重提。 |
| `RB_RESET` | 调用期间复位或等待旧代事务。停止旧流程，检查已生效的副作用。 |

`result.complete` 只说明字段读齐。即使为 1，也要先检查 `rc`。等待检查 `status` 为 2 或 4、`irq_en`、`pending` 与对应 IRQ 均为 1，项号 `index` 从零开始，`progress` 为当前项已确认的字节数。成功时要求最后一项完成且错误字段清零。失败时检查错误码范围和进度，再由用例对照预期检查 `code`、`error_ddr` 和 `error_word`。失败块可能已有部分副作用。禁止根据进度自动重放。

CPU 与 DDR 回调各有一把逐字锁，数组访问中间允许插入其他请求。首个访问错误会中止后续访问，已写入的字保留，失败及未读的字返回 X。写表失败也可能留下部分内容，此时尚未启动 DMA。回调不得递归调用 API。轮询预算只计算 STATUS 读取次数，单次总线停顿需由上层超时监视和复位流程处理。复位时让回调正常返回，直接终止调用线程会遗留锁。

可用 `fork...join` 并行执行两个方向。每个方向只安排一个逻辑调用方负责启动、等待和清中断，跨任务调用按方向关联，没有线程令牌。不要并发使用其他 RAL、后门或 CPU 写同一组 DMA CSR。API 会阻止覆盖当前代的在用描述符表。上层仍须协调数据区之间的读写冲突，保护运行中的源数据及目标节点，并保证只有一套预测器维护同一份 RAL 镜像。

`rst_n` 低电平至少覆盖一个上升沿。上层在复位生效时更新 `epoch()`，每轮推进一次，保持 `in_reset()` 有效直到全环清零且总线旧响应已排空或隔离。API 在每次回调前后检查代数，跨代返回后不再发送本次调用的剩余访问。新一代可重新提交。重建对象或手动递增计数无法清除硬件遗留事务。

公共 sequencer 路径在进入 UVM 仲裁前调用 `req.stamp(signals)`。自有 sequence 若也发 `ring_bus_item`，须在 `start_item` 前盖同一代数。即使请求跨复位一直在排队，driver 也须在每个可能阻塞的排队点之后、发出总线操作前复核，取消时照常 `item_done()`。自有 VIP 回调同样负责取消或隔离内部队列和已发访问，接口返回时复查代数无法撤销已经发出的传输。
