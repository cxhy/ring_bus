# 运行 AXI4 双 DMA 的 UVMF 回归

第三方 DV 复用请从 [UVM / UVMF 接入指南](../dv/README.md) 开始。本文运行原有独立回归。

先看[风险和验收计划](plan.md)。两个运行入口共用同一个 `ring_test`、11 路 UVMF 计分板、实际 RTL 和覆盖组。它们显式选择 AXI 激励来源。默认选择 `svt`，失败时脚本返回非零，不自动改用另一条路径。

## 运行测试

在项目根目录执行。构建使用 [8 个 RTL 文件](../../rtl/axi4/axi4_ring_dma.f) 和[四节点测试环](../axi4/axi4_tb.sv)。在当前 shell 配置 VCS 和 UVM 1.2，设置 `UVMF_HOME` 指向包含 `uvmf_base_pkg` 的目录。可用 `RING_VCS` 指定编译入口，或用 `RING_VCS_ENV` 指定受信任的环境脚本绝对路径。

使用 SVT 时，还需自行安装并授权 AMBA VIP，设置 `DESIGNWARE_HOME` 指向含 `vip/svt` 的目录。脚本从该目录读取 `amba_svt` 和 `common`，版本由 `RING_VIP_VERSION` 指定，默认为 `Y-2026.03`。SVT 和 pins 独立验收。

```bash
SEED="1 184 2026 42 65535" bash verification/uvmf/run.sh svt
```

单独验证 UVMF 检查器、引脚握手和 DUT 时运行下列命令。这条路径不实例化 SVT。反例脚本在临时副本内分别破坏 DDR 写数据、完成条件、设备选通、SYNC 逐跳计时、BID 校验和链路奇偶检查，必须触发指定检查。编译失败、其他断言或超时都不能当成检出。

```bash
bash verification/uvmf/check_writer.sh
COVERAGE=1 SEED="1 184 2026 42 65535" bash verification/uvmf/run.sh pins
TARGET_TIMEOUT=1024 COVERAGE=1 SEED="1 184 2026 42 65535" bash verification/uvmf/run.sh pins
bash verification/uvmf/negative.sh
```

默认保持所有节点的设备超时关闭。第二组 pins 只给业务节点 3 设置 1024 拍超时，增加两次超时和两次复位后重试。两组分别保存、查询 VDB。见[覆盖缺口及证明范围](../axi_formal/fsm.md)。

[写通道定向测试](writer_tb.sv)单独连接 `axi_ring_writer` 和 `rb_io`。测试脚本定义 `RB_SVT` 以关闭内置引脚驱动，由测试直接控制 AWREADY、WREADY 和 BVALID。这里不编译或运行 VIP。测试逐拍检查四拍同沿起步、八拍数据全部先到、复位前已配对的字保留、无地址的数据丢弃及复位后的单字写。三个反例分别要求命中 `DDR_WSTRB`、`DDR_WLAST` 和 `DDR_EARLY_B`。

只复现单个种子时设置 `SEED=184`。不设置时默认种子为 1。每次调用先打印独立日志目录，保留在 `TMPDIR` 或 `/tmp` 下。目录中有 `build.txt`、`compile.log` 和各个 `seed-*.log`。前者记录编译命令和源码摘要。若启用 `COVERAGE=1`，同一构建的所有种子写进 `simv.vdb`。代码覆盖选 `rb_top.fixture.dut`，断言选 `rb_top.fixture`，功能覆盖查 `cpu_cg`、`task_cg`、`outcome_cg`、`split_cg` 及 pins 的 `fault_cg`。

## 定位差异

1. 先检查最早的 UVM_ERROR、UVM_FATAL 或断言。仿真若在首笔请求前退出，该次运行没有 DUT 事务证据。
2. 核对 `PIN_COVER`、`DDR_STALL`、`DDR_ORDER`、`DMA_COVER`、`RING_RESULT` 和 11 路 `SCOREBOARD_RESULTS`。只有一笔未提交的设备写和一次尚未返回的 B 响应允许因复位取消。其余期望记录必须逐笔匹配。
3. 比对表中相应信号。地址使用 CPU 和 DDR 字节地址、环网和设备字地址。环请求记录把节点号放在字地址高六位。数据拍与地址拍单独比较，数据拍记录中的地址字段为零。

| 日志名 | 实测入口 | 对照依据 |
|---|---|---|
| CPU_REQ、IN_REQ、OUT_REQ | 节点 2 发往业务端的 `ring_out` 请求头，按 src 分流 | 目标编号、字地址、操作、块长。桥内 CSR 请求在桥内被消费，通过 AXI 读回检查 |
| PEER_RETURN | 节点 3 发往缺号 4 的请求绕环返回，含广播中的一段 | 检查源、目标、地址、操作和块长。源端还须收到一次地址错误 |
| DEVICE_RD、DEVICE_WR | 寄存器选通或 Memory 选通且 ack | 页和实际选通一致，逐字比较方向、内容、状态与次数 |
| DDR_AR、DDR_R | m0 地址与读数据握手 | 64 位地址、拍数、描述符和数据、RRESP、RLAST |
| DDR_AW、DDR_W、DDR_B | m1 地址、数据及写响应握手 | 64 位地址、拍数、数据、WSTRB、WLAST、BRESP，最终 B 不能晚于成功中断 |

## 代码入口

- [rb_top.sv](rb_top.sv) 和 [rb_io.sv](rb_io.sv) 连接 CPU、DDR、设备和真实节点 3。编号空间为 5，节点 4 刻意缺失。业务 Memory 按测试设置延迟或拒绝，在故障字上不提交写。模拟 DDR 可以先接收数据再返回写错误。
- [rb_links.svh](rb_links.svh) 和 [ring_vip_pkg.sv](ring_vip_pkg.sv) 配置 SVT。CPU 主端宽 33 位。m0、m1 分别接 64 位读、写从端，未使用方向固定为无请求。三端开启协议检查。CPU 与 DDR 间存在环网副作用及分块关系，关闭要求两侧一一对应的系统监视器。两个响应序列共享一份 DDR 存储。
- [rb_bfm.svh](rb_bfm.svh) 是独立的引脚驱动。DDR 读地址等待两拍。写突发轮流让地址先握手、地址与首拍数据同沿握手、全部数据先握手。同一突发的相邻数据拍之间插入一拍停顿。`DDR_ORDER` 根据上升沿的实际握手分类。三种顺序的次数总和应等于 B 响应匹配数与复位取消数之和。
- [rb_io.sv](rb_io.sv) 负责两个环境的 DDR 写入。每个时钟上升沿分别接收 AW 和 W。W 先到时暂存，地址可用后按拍序每字加 4 字节提交。复位清除尚未配对的数据。SVT 在 `peek` 时可能只看到首拍，响应序列只配置响应和延迟。需要推迟 R 或 B 时，立即交还事务，通过 `suspend_response` 挂起响应。
- [rb_test_pkg.sv](rb_test_pkg.sv) 包含 UVMF 环境、CPU 访问、寄存器检查、突发预测和覆盖组。[rb_dma.svh](rb_dma.svh) 按输入任务独立计算每块起止地址、首错和进度，逐字检查结果。[rb_check.sv](rb_check.sv) 只观察公开信号。各流按序比较，跨流先后关系另用特定场景检查。
- [rb_dma_cases.svh](rb_dma_cases.svh) 检查两方向参数和描述符边界。[rb_peer_cases.svh](rb_peer_cases.svh) 从节点 3 发起远端访问、广播和时间同步。
- pins 另跑 [CPU 异常突发](rb_cpu_cases.svh)和[错误 ID 与复位](rb_recovery.svh)。启用业务节点超时后再跑[隔离与恢复](rb_timeout.svh)。

## 链路故障与恢复

[链路故障用例](rb_faults.svh)通过节点 3 到桥的 49 位返回链路注入 14 个故障。注入只持续一个采样沿，正常时链路透明。检查器每拍比较预期和实际 `link_fault`，故障发生前、复位后和其他测试中都要求它为零。保留了输出奇偶校验和节点 3 故障检查。

默认 pins 每个种子有 84 次运行中复位，超时组有 86 次。查找 `LINK_CASES` 和 `fault_cg.link_errors`，目标为 9/9。无主响应、无在途请求的回环和地址不匹配三种情况分别由节点 0、1、2 检出。另测两种 DATA 错误、奇偶错误、非法类型和 TOKEN 保留位。故意关闭奇偶检查的反例必须触发 `fault arrival`。

见[覆盖缺口证明](../axi_formal/fsm.md)。

## 桥内节点的资源优化回归

逐拍等价和反例的运行入口见[形式验证说明](../axi_formal/README.md)。[节点 3 的用例](rb_peer_cases.svh)分别写入两个 DMA 的 DDR_LO，再对低位相同的 Memory 地址发起八字读写。检查 ADDRESS 应答并从 AXI 和环上读回原值，覆盖错误地址别名、丢弃尾拍和回复反压。
