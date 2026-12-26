# 在自己的环境中验证 ring_bus

先在原样交付的 IP 上复现算例，再换自己的设备和互连。只需验证 RTL 读写和驱动时，使用 IP 包即可。要把事务 API、观察器或寄存器模型接到已有 UVM 环境，再取同版 DV 包。

## 用开源工具建立基线

在[首仿](start.md)工具之外准备 Python 3.10+、GCC、awk、grep、sed、cmp 和 diff。在 IP 根运行

```bash
bash integration/verify.sh
```

以整个脚本退出码为准。脚本会跑[配置检查、路由、驱动、独立系统和容量用例](../../integration/verify.sh)。负例会故意缺文件、错置寄存器偏移或给出非法参数，检查命中预期错误才通过。日志中的 `csr_reset=36` 表示两个 DMA 通道共 36 个寄存器的复位读检查。

有 Yosys 和 yosys-abc 时，用 `bash integration/verify.sh --formal` 追加[复位控制器的仿真与形式检查](../../verification/integration/reset/README.md)。证明范围见该页的性质与假设。目标平台的旧事务是否全部排空，要从实际端口观测。

## 核对 IP 和 DV

将两份归档、对应的摘要和可信渠道取得的配对清单放进空目录，按[双包验配](../../integration/README.md#同时交付-ip-和-dv)解压到两个不同目录。以下命令从两个目录的共同上级执行，目录中只放这一版。

```bash
python3 ring_bus-*/integration/check_pair.py ring_pair-*.json ring_bus-*/ ring_dv-*/
```

检查 `PASS IP and DV` 后的完整提交号。工具会拒绝多出的文件，也会核对两个包共享的 RTL、清单和 RALF。保留原件，另建构建目录。不要把两份 RTL 都编入仿真。

## 选择复用范围

以下相对路径从 **DV 根目录** 解析。已有环境保留 top、时钟、复位和唯一的 `run_test()`。嵌套的 `-f` 和 `+incdir` 也要从相同基准解析。

| 目标 | 加入工程 | 完成条件 |
| --- | --- | --- |
| 从 sequence 访问节点和 DMA | `-f verification/dv/api.f` | 按 `verification/dv/API.md` 实现回调，运行其中的 `load_word`，核对读回 `0x23456789`。先确认节点 3 字 4096 可用 |
| 仅观察或加入计分板 | `-f verification/dv/dv.f` 已含 API | 按 `verification/dv/OBSERVE.md` 接引脚或外部 TLM。每条流记录实际来源和期望来源 |
| 把 DMA 挂到现有 RAL | 按 `verification/dv/ral/RAL.md` 配置模型和 adapter | 自动预测与显式预测二选一。用前门触发命令，核对实际地址。默认示例假定 128 MiB 槽宽 |

**更换窗口后先核对 RAL。** 显式容量实例须用导出的 RALF 重新生成模型，重配前门映射和测试中的期望地址。8 MiB 示例的 IN、OUT 的 DDR_LO 分别在 `0x20008` 和 `0x40008`。DV 包里的 `ring_ral_pkg.sv` 自检固定使用默认地址，`dma_backdoor.svh` 按地址位 [32:27] 选通道。两者都不能直接用于这个实例。先在前门核对两组偏移与 PAGE_7，再决定是否单独适配后门。

1. 一个 DUT 使用同一份 `ring_config`。设定系统基址、DDR 闭区间、目标位图和模式。显式配置时，在导入 `ring_dv_pkg::*` 的作用域包含[导出](capacity.md)的 `rb_capacity.svh` 并调用 `apply_ring_capacity(cfg)`。再按权限设 `cfg.targets`。例中 4 和 7 都开放时为 `64'h90`。
2. 主动模式 `UVM_ACTIVE` 须为 `cfg.signals` 提供 `ring_state` 实例，实现 `in_reset()`、复位代数 `epoch()` 和稳定的两位 `irq()`。把 `cfg.cpu` 的 `ring_cpu.access` 接到已有 AXI 激励，`ring_memory.access` 接到 DUT 使用的 DDR。被动模式 `UVM_PASSIVE` 不绑定这两个回调，由上层产生事务。不要让预装和读回各自访问独立的 DDR 副本。
3. 检查 `cfg.valid()`。被动模式这里只检查 CPU 和 DDR 回调为空，还要独立核实地址和权限。主动访问为每个 DUT 共享一个 `ring_api`。外部 CPU 主机也要参与同一套选页互斥。复位后丢弃已取消的队列项。核对每次返回值，避免将错误读出的零当成有效数据。

## 先证明检查器能报错

需要已配置的 VCS 和 UVM 1.2。从 DV 根目录运行

```bash
set -e
SEED=1 bash verification/dv/run.sh smoke
bash verification/dv/run.sh contracts
SEED=1 bash verification/dv/run.sh matrix
```

- `smoke` 走 pins，使用带 DUT 的参考环境。核对 `PASS smoke seeds=1`、正常用例的 `[DV_PASS]`、11 路 `[RB_STREAM]` 和零 UVM_ERROR/FATAL。
- `contracts` 不带 DUT。核对 API 67 项、容量 24 项与无引脚 TLM 检查。
- `matrix` 比较嵌入式、回调、被动等接法。`+CORRUPT` 应报 `RB_MISMATCH`，漏事件报 `RB_PENDING`，重复事件报 `RB_UNEXPECTED`。预期错误由脚本核对，最后应打印 `PASS matrix seeds=1`。

在自己的工程里先跑一次正确数据，再只翻转一处预期值。若两次都通过，先查接线、流归属、计分板是否收到事件。恢复正确值后补测[部分完成与旧响应清除](recovery.md)。pins、商业 VIP、形式检查各自记录结果，核对[能力边界](limits.md)。
