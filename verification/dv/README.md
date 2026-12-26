# 将 ring_bus 接入已有 UVM 或 UVMF 工程

上层保留 top、时钟、复位、AXI agent、DDR 和唯一的 `run_test()`。已有激励框架只需传入访问回调。需要环网检查时，在现有 env 下增加一个 `ring_subenv`。SoC 已有激励和寄存器树时，推荐只接被动检查和一个 RAL 子图。

| 你要做的事 | 加入上层 filelist 的条目 | 入口 |
| --- | --- | --- |
| 从 testcase 或 virtual sequence 调用节点、Memory、DMA | `-f verification/dv/api.f` | [API 与错误处理](API.md) |
| 同时复用引脚观察、计分板或参考预测 | `-f verification/dv/dv.f`，已经包含 api.f | [被动接线与事件格式](OBSERVE.md) |
| 只消费引脚事件或只传入外部 TLM 事件 | `verification/dv/ring_observer.sv` | [实际值与期望值](OBSERVE.md) |
| 接入 DMA 寄存器模型 | 在 API 后增加 [RAL 包](ral/RAL.md) | [独立图、子图、前后门](ral/RAL.md) |
| 评估替代接法、测试范围和遗留风险 | 沿用下方独立工程命令 | [代码依赖和实验记录](RESULTS.md) |

上述条目从交付包根目录解析。上层若在其他目录编译，请将相对源文件、`+incdir` 和嵌套 `-f` 一起重定位。不要重复编译同名 package。核心只依赖 SystemVerilog 和 UVM，无 UVMF、SVT、固定实例路径或生成寄存器模型依赖。

## 先运行一个独立工程

使用已配置 VCS 和 UVM 1.2 的 Linux shell，需 Bash、GNU coreutils、awk、sed、grep 和 diff。交付包不含商业工具、许可证、UVMF 或厂商 VIP。已用 VCS W-2024.09-SP1 实测。未验证其他仿真器。

需要与 IP 配套交付时，维护者在仓库根运行 `python3 integration/package.py --with-dv 输出目录`。接收方先用可信的 `ring_pair-*.json` 和 IP 包内的 `integration/check_pair.py` 核对两份原始目录，再进入 DV 包根，从摘要校验开始。两包的 `REVISION` 应指向同一完整提交。

以下 `export.sh` 供开发时从当前工作目录复制源码，允许包含尚未提交的改动。它不签发版本记录，不能替代配套交付。

```bash
bash verification/dv/export.sh /tmp/ring-dv-kit
cd /tmp/ring-dv-kit
sha256sum -c --quiet SHA256SUMS
bash verification/dv/run.sh smoke
```

脚本打印 `Logs` 路径，使用新目录编译，保留源码快照、编译日志和每个用例的日志。带 DUT 的正常用例必须出现 `[DV_PASS]`、11 路 `[RB_STREAM]` 和零 UVM_ERROR/FATAL。检查进程返回码，单看仿真器退出码可能漏掉 UVM_FATAL。交付包中的源码受清单校验，做二次开发时请保留原包，另建工作副本并更新清单。

| 命令参数 | 实际执行内容 | 额外环境 |
| --- | --- | --- |
| `contracts` | 不带 DUT 的 API 边界与无引脚 TLM 测试 | 无 |
| `smoke` | UVM 主机与真实 AXI4、双 DMA、node_biu，pins 驱动 | 无 |
| `matrix` | 同负载的 8 种装配、排队跨复位、5 项预期失败 | 无 |
| `ral` | UVM 主机，独立图、子图、显式预测，交叉检查前后门 | ralgen、C++、VPI |
| `uvmf` | UVMF 父环境，改变 HDL 层次及基址，重复三组 RAL 测试 | 同上，并设置 `UVMF_HOME` |
| `svt` | 上层 UVMF 创建一个 AXI master 和两个 slave，接原厂 VIP | UVMF、SVT 与有效许可，单独判断结果 |

```bash
bash verification/dv/run.sh contracts
SEED="1 184" bash verification/dv/run.sh matrix
bash verification/dv/run.sh ral
UVMF_HOME=/path/to/uvmf/payload bash verification/dv/run.sh uvmf
UVMF_HOME=/path/to/uvmf/payload DESIGNWARE_HOME=/path/to/vip-root \
  RING_VIP_VERSION=Y-2026.03 bash verification/dv/run.sh svt
```

`UVMF_HOME` 下应有 `uvmf_base_pkg`。厂商目录应有 `vip/svt/{amba_svt,common}/$RING_VIP_VERSION`。可设 `RING_VCS` 指向本机编译器。SVT 失败时脚本不切换后端。pins 和 contracts 可单独运行。

## 环境与所有权

```text
上层 test / virtual sequence ── 共享 ring_api ── ring_cpu ──────┐
                                     │                         │
                                      └─ ring_memory ────┐      ▼
上层 RAL root ── 子图 / 独立图 ── adapter ────────────┼─ CPU sequencer / VIP
       ▲            └─ 可选后门 ───────────┐             │      │ S_AXI
  唯一预测器                              ▼             │      ▼
       └─ 完成事务                   AXI4 转接桥 + DMA IN / OUT
                                      │        M0 读 / M1 写 ↕
上层时钟、复位、IRQ ── ring_state       │            唯一 DDR 模型
                                 ring_out ── node_biu ── 设备端口
                                      │          │       │
                 ring_tap ◀────────────┴──────────┴───────┘   同时采样 M0/M1
                    │
                 monitor.ap ── 实际事件 ──▶ scoreboard.actual
上层意图 / 独立数据 ── ring_reference ──────▶ scoreboard.predict
```

| 资源 | 谁创建和管理 | 接入规则 |
| --- | --- | --- |
| 时钟、复位、IRQ | HDL 顶层和平台复位控制器 | tap 在上升沿采样。示例在下降沿切换复位，低电平覆盖 8 个上升沿。全环一起复位，平台保证清除或隔离旧 R/B。 |
| CPU AXI | 上层唯一 master、sequencer 和 driver | 系统地址传给上层。仅接在本地从口时减一次基址。API 和 RAL 走同一物理通路。 |
| DDR | 上层已有互连、DDR 模型或示例两个从端 | M0 读数据及两个方向的描述符，M1 写数据。预装、回读和总线访问共享同一个存储。 |
| 节点设备 | 上层设备模型或真实外设 | 每个 tap 连接一个受测设备。由上层决定权限、延迟、副作用和异常。 |
| RAL | 模块 DV 自建，或由 SoC 根图持有子图 | 自动预测和显式预测二选一。API 绕过 RAL 时，自动预测看不到这些访问。 |
| 激励和检查 | 上层负责用例、objection、超时和期望 | 组件不启动 test、复位或后台激励。每条流一个实际源、一个独立的期望来源。 |

## 分步接入

### 1. 在自己的总线层实现三个回调

参考 [host_ports.svh](example/host_ports.svh)。把 `soc_cpu.access` 中的驱动替换成已有 CPU 读写 sequence 或平台任务。把 `soc_memory.access` 接到已有 DDR 模型的预装和读回服务。用 `ring_state` 提供复位状态、每次复位递增的代数及 IRQ。参考工程的 `soc_state.track()` 在父环境 run_phase 持续跟踪复位。

若已有原生 VIP transaction，保留其类型，在 `ring_cpu.access` 里启动上层 sequence。若上层直接采用 `ring_bus_item`，用 `ring_seq_cpu bridge = new(cpu_seqr, signals)`。driver 拿到请求先检查 `req.canceled()`，旧请求填 `RB_RESET`，新请求完成后回填数据与状态，最后调用一次 `item_done()`。两种方式只选一种。不要在真实 SoC 实例化示例的 `rb_io`，它带有主动逻辑和存储。

### 2. 配置单个实例

下面是父 env 的 build 和 connect 阶段片段。假定 `cpu_port`、`ddr_port`、`signals` 和 `tap` 已由上层创建，`vsqr.api` 类型为 `ring_api`。把地址和节点掩码换成实际 SoC 的值。完整代码在 [soc_pkg.sv](example/soc_pkg.sv)。

```systemverilog
import ring_dv_pkg::*;
import ring_observer_pkg::*;
import ring_env_pkg::*;
ring_env_config cfg;
ring_subenv ring0;

function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cfg = new("ring0_cfg");
    cfg.mode = UVM_ACTIVE;
    cfg.cpu = cpu_port;
    cfg.mem = ddr_port;
    cfg.signals = signals;
    cfg.base = 64'h8_0000_0000;
    cfg.nodes = 5;
    cfg.targets = 64'h8;
    cfg.m0_first = 64'h10_0000_0000;
    cfg.m0_last  = 64'h10_ffff_ffff;
    cfg.m1_first = cfg.m0_first;
    cfg.m1_last  = cfg.m0_last;
    cfg.tap = tap;
    cfg.streams = '1;
    uvm_config_db#(ring_env_config)::set(this,"ring0","cfg",cfg);
    ring0 = ring_subenv::type_id::create("ring0",this);
endfunction

function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    vsqr.api = ring0.api;
    vsqr.sb = ring0.sb;
    vsqr.model = new(ring0.sb,3);
endfunction
```

只需要 API 时用 `ring_config` 配置同样的主动资源，检查 `cfg.valid()` 后直接 `vsqr.api = new(cfg)`。不创建子环境。一个物理子系统共用一个主动 API，对不同实例分别创建对象和绑定。不要跨实例使用通配符。

### 3. 选择检查路径

- **模块级**。接全套 [tap 引脚](example/soc_top.sv)，设 `streams='1`，由子环境连接 monitor 和计分板。每个预期握手都要有对应的模型预测。
- **子系统级**。已有监测器时将 `cfg.tap` 留空，父环境在 connect 阶段执行 `host_monitor.ap.connect(ring0.sb.actual)`。异构 VIP 按[事件表](OBSERVE.md)转换。已有自己的计分板时设 `streams='0` 并连接 `ring0.mon.ap` 到上层。掩码默认是零，需要主动选择由组件负责的流。
- **SoC 级**。设 `cfg.mode=UVM_PASSIVE`，不绑定 `cpu` 和 `mem`。只保留 tap 或外部 TLM 实际源，照常接期望值。所有驱动和模型维护留在上层。若整个 SoC 没有可见的设备端口，明确由哪一侧检查每条流。观察不到的行为不能据此签核。

### 4. 编写用例并收尾

在 testcase 或 virtual sequence 中取同一个 `api`。单独使用 API 时参见[单字搬运](API.md)。启用计分板时必须先预测。以下片段放入持有 `soc_vseqr v` 的任务，沿用示例的 `require_status` 和 `retire`。

```systemverilog
ring_job job = '{64'h10_0000_2000, 3, 'h9000, 4};
ring_word words[] = '{32'hcafe_beef};
ring_status rc;
ring_result result;
v.api.ddr_write(job.ddr, words[0], rc);
require_status("preload", rc);
v.model.dma(RB_IN, job, words);
v.api.dma_in(job, 128, result, rc);
require_status("IN", rc);
retire(v.api, RB_IN);
v.sb.check_empty();
```

[scenarios.svh](example/scenarios.svh) 给出实际可运行的寄存器、Memory、双向直接及列表、并发、超时续等、错误快照、清中断和复位。列表按执行顺序为每项调用一次 `model.descriptor` 和 `model.dma`。成功参考模型只处理一个已选业务节点，按独立输入推算分块，错误、取消及多源仲裁顺序由上层参考模型显式预测。不要从 monitor 实际值反推期望值。

结束前等所有调用返回，核对 IRQ、结果和实际目的数据，执行 `check_empty()` 并核对每条必测流的活动量。示例另设 2 ms 仿真看门狗。轮询次数无法解除一笔永久反压的总线访问。复位时停止新调用，完成或取消排队与在途请求，等前门写返回后重置 RAL 镜像，再开放新一代。部分完成的写不回滚。

## 常见接入失败

| 首个报错或症状 | 优先核对 |
| --- | --- |
| `RB_CONFIG`、`RB_SEQ`、`RB_PASSIVE` | 精确的实例配置、主动模式回调、是否错用被动 API、是否漏记请求代数 |
| `RB_MISMATCH`、`RB_UNEXPECTED` | 流名和索引、字与字节换算、预测登记顺序、重复连接、DDR 是否同一份 |
| `RB_PENDING`、`RB_CANCEL` | 是否漏传握手或复位，实际复位前剩余项是否等于明确声明的取消数量 |
| `RB_BUSY`、`RB_BLOCKED` | 是否有未消费的提交、未清 IRQ 或结果不明的写。不要通过新建 API 抢占通道 |
| `RING_RAL` | 地址基址是否叠加两次，VPI 字符串和实际实例路径是否一致，预测器和镜像复位顺序 |
| SVT 启动失败 | 检查厂商环境和授权。未运行到首笔事务时不能判定 VIP 功能通过 |
