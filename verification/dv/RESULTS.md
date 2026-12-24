# DV 接入评审与对照记录

基线为 ring_bus `a9871f6`。评审对象是已有 AXI4 转接桥、双 DMA、node_biu、双通道 RALF 和 UVMF 验证环境。生产 RTL、协议和寄存器源文件保持原样。以下数据来自 VCS W-2024.09-SP1、UVM 1.2、1 ns / 1 ps 和 10 ns 时钟，UVMF 版本为 2023.4_2。测试命令和环境要求见[接入指南](README.md)。

## 现有代码的复用边界

下表以完整仓库为准。独立包仅带示例编译所需的原始文件，不需要旧 test 或旧检查器。

| 原文件和入口 | 实际依赖及冲突 | 接入处理 |
| --- | --- | --- |
| `verification/uvmf/rb_top.sv` | 创建时钟、`io`、`fixture`，用 `uvm_test_top*` 发布 pins，固定 VIP 路径，调用 `run_test("ring_test")` | 保留为原回归入口。新 top 使用自己的实例名和精确的父环境路径 |
| `verification/axi4/axi4_tb.sv` | `NODES=5`，桥占 0，DMA 占 1、2，外部通用节点占 3，缺号 4。测试钩子允许同伴命令和故障注入 | 只用于示例。SoC 自有 DUT 无需此 fixture 或 `RB_UVMF` 宏 |
| `verification/uvmf/rb_io.sv` 和 `rb_bfm.svh` | 除引脚外还有设备模型、`device`、`ddr`、复位任务、DDR 写提交。pins 配置还会驱动 CPU 和 DDR 应答 | 只在上层示例实例化一次。公开监测接口全是采样信号，存储回调直接访问宿主存储 |
| `ring_vip_pkg.sv`、`rb_links.svh` | `ring_env` 继承 UVMF，配置 1 主 2 从。CPU 走 master[0]，DDR 从端 sequence 读同一 `io.ddr`，写提交仍在 `rb_io` | 仅在 svt 分支由父环境创建。自有 VIP 在自身体系内实现 access、复位取消及完成通知 |
| `rb_test_pkg.sv::rb_env` | 通过 pins 取句柄，编译宏选择 BFM 或 VIP，直接检查关联数组 | 公开 API 只接受实例配置。sequencer、回调、存储和复位证据由父环境注入 |
| `ring_test`、`rb_dma*.svh`、`rb_*cases.svh`、`rb_recovery.svh` | 激励、地址计算、预期数据、异常和复位顺序依赖 test 内部成员，直接给 mon 送预测 | 独立的 `ring_reference` 只接受上层意图。示例由 testcase 或 virtual sequence 启动同一组任务 |
| `rb_check.sv::rb_checker` | UVMF 11 路有序计分板，检查 CPU 突发、DMA 读写长度、停顿和中断。audit 固定复位次数及两条流的取消数 | 保留完整回归。可复用组件提供 11 路事件和逐流比较，按每次复位的预声明精确检查取消数 |
| `rb_check.sv`、`ring_test` 的覆盖组 | CPU burst、方向、列表、目标、边界、结果、故障等与原测试活动绑定 | 新 monitor 采样事件及 M0/M1 突发长度。父环境继续采样本身的业务覆盖。原覆盖目标不移除、不豁免 |
| `ral/ring_dma.ralf`、`verification/ral` | 2 × 18 个 DMA 寄存器。原独立 RAL TB 有自身顶层，后门需要 HDL 相对路径和 VPI 全名，ralgen 可能发布全局调试句柄 | 使用同一 RALF。派生 include 去掉已知全局发布，仅从父组件传递句柄。后门显式绑定到当前实例 |

## 实验方法

用 [run.sh](run.sh) 在不同临时目录编译导出的白名单源码。真实 DUT 配置为 ID_WIDTH=4、NODES=5，启用 RING_ASSERT。每个比较组固定 seed 和负载。payload 由 seed、模式、项和字索引确定，pins 按 seed 和 CPU 请求序号初始化该次事务的随机延迟。时间为模拟时间，含初始化、轮询及用例收尾，不能推算计算机执行速度或 RTL 性能。

负载包含单字寄存器、跨页 Memory、缺号返回和反压、直接 IN/OUT、双项列表 IN/OUT。直接任务从 DDR 页末倒数两字和环页末倒数三字起搬 13 字，触发两种边界和 8 字上限。故障部分核对 SLVERR 的错误码 3、出错 DDR 和环字地址、IRQ 与 W1C。同向重复提交返回 BUSY，IN 读数据停顿时先让 OUT 完成，再恢复 IN。最后复位取消一笔待回的 DDR_R 并重新提交。

### UVM 组装与调用对照

执行 `SEED=184 bash verification/dv/run.sh matrix`。同一个已编译的主机通过参数选择互斥的对象创建和连接路径，每个变体独立启动仿真。八组均为 241 次 CPU 调用、DDR 回调写 48 字读 31 字、294 个事件匹配、1 个精确取消，结束时间均为 54.16 μs。逐流比较与基准一致，UVM_WARNING、UVM_ERROR、UVM_FATAL 均为零。

| 独立变体 | 实际改变的上层代码和依赖 | 检查与调试差异 | 建议 |
| --- | --- | --- | --- |
| 默认 embedded | set 一份 cfg、create 一个子环境、传出 API。子环境自动接 monitor 和计分板 | 层次为 host.ring.mon 和 host.ring.sb | 模块或子系统需要完整检查时采用 |
| `+BARE` | 父环境直接 new API、创建 monitor 和计分板、发布 tap、连接一个 analysis port | 事件数与嵌入版相同。父环境承担检查器配置 | 只要激励时进一步省去监测和计分板，编译 api.f 即可 |
| `+TASK` | 用一次任务调用替代一次 sequence.start，省去 10 行 soc_smoke 封装 | 共用同一组任务及虚拟 sequencer 句柄，便于单步定位 | testcase 可直接调用，已有 vseq 体系保留 sequence |
| `+CALLBACK` | 直接传 CPU 回调，无示例 CPU sequencer、24 行 driver 类和端口连接 | 省掉一次仲裁，仍需由回调保证串行和取消。比较用同一个 pins 驱动 | 原生 VIP 类型不同时优先在回调内复用其现有 sequence |
| `+TLM` | 父环境创建 monitor 并显式连接子环境 sb.actual | 子环境不再接 tap，仍使用同款监测器。无引脚外部源另由 contracts 验证 | 已有独立总线 monitor 时转事件输入 |
| `+HOST_CHECK` | 父环境创建计分板，订阅子环境 mon.ap | 比较错误定位到 host.checker，使用相同计分板实现 | SoC 有自己的比较策略时直接订阅 |
| `+PASSIVE` | 子环境不持有 CPU 或 DDR，主动 API 由父环境单独建立 | 试写 CPU 和 DDR 都返回 PASSIVE，两个计数器均无变化 | 已有发起者的 SoC 优先选用 |
| `+BASE=0 +PASSIVE +TLM +CALLBACK +TASK` | 组合四条路径，将系统基址从 0x8_0000_0000 改到 0 | 其余负载不变，检查地址未叠加两次 | 接入后保留零基址及非零基址回归 |

代码量按示例中的具体类和创建、连接操作计算。计数包括声明和结束行，可从 [host_ports.svh](example/host_ports.svh)、[soc_pkg.sv](example/soc_pkg.sv)、[scenarios.svh](example/scenarios.svh) 复核。各组均无需修改原 UVMF 的 SV 源或用例。通用组件用 UVM 基类，换 UVMF 父环境时示例只切换基类和导入，额外编译两个 UVMF 基础源文件。VIP 原生回调的实际移植量取决于上层 transaction 类型。

第九组 `+QUEUED_RESET` 先占住 sequencer，让写在复位前排队，复位释放后再放行。初版 seed 1 在 445 ns 多出一笔 CPU_REQ。现由请求携带复位代数，driver 取消旧请求且正常 item_done。回归要求丢弃恰好一笔，传输计数不增加。

### 每条流的核对结果

| 流 | CPU_REQ | IN_REQ | OUT_REQ | DEVICE_RD | DEVICE_WR | DDR_AR | DDR_R | DDR_AW | DDR_W | DDR_B | PEER_RETURN |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 预期 | 39 | 13 | 12 | 67 | 37 | 19 | 51 | 12 | 32 | 12 | 1 |
| 匹配 | 39 | 13 | 12 | 67 | 37 | 19 | 50 | 12 | 32 | 12 | 1 |
| 复位取消 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 |

该组没有 ignored 事件。CPU_REQ 是离开桥的请求头，DMA 本地 CSR 不会全部上环。设备事件只对应受测节点，外部节点返回的请求头合并到 PEER_RETURN。环包全字段、CPU AXI 完整协议及多节点仲裁的覆盖仍需上层和原回归负责。

### RAL、层次和资源对照

`SEED=1` 分别执行 `ral` 和 `uvmf`。前者使用 `soc_top.fixture.dut` 和 0x8_0000_0000。后者使用 `soc_top.cluster.fixture.dut` 和 0xc_0000_1000。每个主机依次跑以下三组，分别对比 CPU trace 的序号、读写方向、系统地址、总笔数、流计数和用时。每组 248 次 CPU 访问、294 个匹配事件、2 次运行中复位、56.57 μs。每组的 6 笔 RAL 正常前门访问均已计入，后续另有一笔刻意打断的前门写。轮询次数取决于返回延迟。

| 挂接 | 上层增量 | 观测结论 |
| --- | --- | --- |
| 独立图、自动预测 | 一个 ring_ral、一个 adapter，共用 CPU sequencer | 两个通道 DDR_LO 前门写、后门读、后门写、前门读、恢复及拒绝写检查均通过 |
| 父图子图、自动预测 | 改用 add_ring_submap，插入根图锁定之前 | 同主机的地址序列和结束时间一致。父图持有地址和生命周期 |
| 子图、显式预测 | 关闭自动预测，父环境增加一个 uvm_reg_predictor、转换器和一个完成端口连接 | 在途写取消后再重置镜像。API 绕过 RAL 直接写入后，IN.DDR_LO 镜像为 0x2000，OUT.DDR_LO 保持复位值 |

六组 UVM_ERROR/FATAL 均为零。UVM 1.2 对带层次分隔符的资源名报告 `UVM/RSRC/NOREGEX`，每个主机按表中顺序分别 2、3、3 条，均保留。显式预测源是示例唯一 CPU driver 的成功完成事件，多主机场景应改接覆盖所有主机的总线监测器。前后门共用同一物理寄存器。未新增业务节点字段或读改写机制。

### 负例与验证边界

| 测试 | 触发点 | 判据与实测 |
| --- | --- | --- |
| `corrupt` | 预测后翻转实际 DDR 首字最低位 | 在 DDR_R 第 0 项检出 RB_MISMATCH |
| `lost` | 构造一笔没有实际事件的 B 预测 | 收尾检出 RB_PENDING |
| `duplicate` | 人工重发一条 DDR_B 事件 | 上层计分板检出 RB_UNEXPECTED |
| `owner` | 向被动实例绑定主动资源 | build 阶段检出 RB_CONFIG |
| `cancel` | 故意不声明复位待取消的 DDR_R | 复位采样检出 RB_CANCEL |
| `contracts` | mock CPU、DDR、IRQ 和复位，另由外部 analysis port 注入 W 与 RESET | 67 项 API 检查通过，含 65535 项列表和越界、异常确认、并行调用。无 tap 的 TLM 用例通过。两者均未运行 DUT |
| 原 UVMF pins | 超时参数 0 和 1024 各跑 seeds 1、184、2026、42、65535 | 原 11 路计分板、完成时间、反压及覆盖报告与 P0 基线一致。两组均命中 537/656 个分支向量，119 个未命中，不作覆盖率签核 |
| 原环境回归 | `verification/uvmf/negative.sh`、`verification/ral/vcs.sh` | WDATA、提前完成、设备选通、SYNC 跳数、忽略 BID、忽略奇偶校验 6 个变体均被检出。原 36 个寄存器和生成的 UVM 模型通过 |
| SVT | `svt` 模式，AMBA Y-2026.03，seed 1 | 编译及展开成功。仿真在首笔请求前退出，UVM_ERROR 与 UVM_FATAL 各 1，无 DUT 事务，未通过运行验收 |

上述故障注入包含真实 DUT 数据扰动、预期协议错误以及检查器层的合成故障。旧回归运行命令只在完整仓库提供。原厂 VIP 的授权恢复后需单独重跑并核对事务和计分结果。示例的排队、停顿、复位注入依赖 pins 驱动，第三方 VIP 的内部排队和平台旧响应隔离仍需其自身的测试。

## 建议保留的选择

推荐按已有资源选择轻量 API、嵌入环境或被动订阅，复用现有总线主机和 DDR。三种方式共用业务调用和错误语义。默认配置不驱动。当前交付不规定必须使用哪种 sequence 风格、VIP 品牌或 RAL 树形。是否把某个 UVMF/VIP 版本列为保证支持的产品组合，以及是否扩展多设备联合计分和外部节点字段，由项目负责人决定。
