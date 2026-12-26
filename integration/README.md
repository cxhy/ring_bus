# AXI4 双 DMA 与 ring_bus 接入指南

交付入口为 [axi4_ring_dma](../rtl/axi4/axi4_ring_dma.sv)。一个 AXI4 从口接 CPU，M0 负责两个方向的描述符与 IN 数据读取，M1 负责 OUT 数据写回。核心和所有业务节点共用时钟与同步低有效复位。

第一次使用请先[运行首仿](../docs/user/start.md)，再按[用户手册](../docs/user/README.md)选择集成、编程或验证任务。以下步骤用于验收整套交付。

## 首次验证

仓库维护者在干净的交付文件上运行 `python3 integration/package.py <输出目录>`。脚本只从 HEAD 提取公开文件，包名含提交号前 12 位。对外提供 tar.gz 和同名 .sha256。摘要用于检出不一致，来源可信性由交付渠道保证。

接收方用 `sha256sum -c <包名>.tar.gz.sha256` 核对收到的归档。解压，进入含 REVISION 的目录，执行以下命令。

```sh
bash integration/verify.sh
```

需要 Linux、Bash、GNU coreutils、awk、make、Python 3.10+、GCC、G++ 和 Verilator。可用 VERILATOR 选择可执行文件。实测 Verilator 5.052、GCC 14.2。可加 `--formal` 复验复位控制器，额外需要 Yosys 和 yosys-abc。独立包不使用 Git、UVMF 或商业 VIP。脚本在临时目录编译，在副本中执行缺文件、寄存器偏移漂移和非法参数负例。

脚本还会展开[容量参数矩阵并仿真三种窗口与节点组合](../verification/capacity/README.md)。容量配置的导出工具可单独验证，运行 `uv run --no-project integration/capacity/test_export.py`。工具需要 Python 3.11+ 和 pyslang 12.3.0，直接编译 RTL 不需要这两项。

## 同时交付 IP 和 DV

维护者从同一个干净提交生成两份独立归档。以下命令在仓库根执行，要求 Git、Python 3.10+、Bash、GNU tar 和 GNU coreutils。输出目录只放本次构建的文件。

```bash
out=$(mktemp -d)
python3 integration/package.py --with-dv "$out"
ls "$out"
```

保留两个 `.tar.gz` 和对应的 `.sha256`。通过可信渠道另行提供 `ring_pair-<提交号前12位>.json`。其中的 `revision` 是完整 Git 提交号，`ip` 和 `dv` 分别列出解包后每个文件的 SHA-256。协议以该提交的三份规格及各自摘要为准。清单记录对应版本，不能证明作者身份、分发授权或跨版本兼容性。

接收方从只含这一组文件的新目录执行以下命令。先确认来自可信渠道的完整提交号符合预期。验配前保持两个解包目录原样，不要在其中构建或存放日志。

```bash
set -e
sha256sum --check --strict ring_bus-*.tar.gz.sha256 ring_dv-*.tar.gz.sha256
tar -xzf ring_bus-*.tar.gz
tar -xzf ring_dv-*.tar.gz
python3 ring_bus-*/integration/check_pair.py ring_pair-*.json ring_bus-*/ ring_dv-*/
(cd ring_bus-*/ && bash integration/verify.sh)
```

验配检查完整提交号、文件增删、文件内容及两包共用的 RTL、编译清单和 RALF。出现差异时重新取同版包，不能重算包内摘要后继续。DV 的工作树导出没有版本绑定。配套包验过后，按 DV 包内的 `verification/dv/README.md` 在有许可的环境运行对应仿真。

## 维护者复验

在完整 Git 仓库的干净检出中运行 `bash verification/integration/ci.sh`。使用上文的打包和复位形式工具，另需 sed、grep、diff、GNU Make 及可执行的临时目录。脚本保留工具版本、提交号、日志、两包及清单，路径见第一行。只有末行 `PASS open checks` 含预期提交号且进程返回 0 才算通过。

该命令核对 RALF、首页示例、ID_WIDTH=4 的 seed 301、错误 WRAP 地址和首拍错误，接着双建、验配，在独立目录运行 `verify.sh --formal`。配置测试从 JSON 独立检查 SV 与 C 的位宽、节点、超时、DDR 边界、CPU 基址和 C 目标位图。故意损坏的样本必须出现指定诊断。只跑 lint 不能排除非法参数。门禁未执行完整随机回归、商业 UVM、SVT 或全芯片签核。

升级时运行 `python3 verification/integration/interfaces.py <已评审的提交号>`，或把该提交号作为 `ci.sh` 的参数。检查范围包括顶层和节点声明、环头编码片段、两处接入模块声明、清单、三份规格、C 头文件、RALF 以及选定的 DV 和脚本源码。出现差异时返回非零，列出需要复核的行。文本差异可能只涉及格式。未报差异也不能保证时序、错误语义或二进制兼容。保留原工程、驱动和 DV，对换入的 RTL 复跑正反例。

报告故障时附上提交号、平台清单、工具版本、命令、后端、种子、首个异常和预期结果。商业仿真的 pins、SVT、RAL 和形式证明分别记录，缺少依赖的路径标为未验证。

## 指定 CPU 窗口与节点容量

在 [SV 实例](capacity/board.sv)中指定 `WINDOW_BYTES` 和 `DEVICES`。[选页规则](../docs/spec/axi4-bridge.md#容量参数)定义直映范围、复位和并发访问次序。例化参数是容量配置的唯一输入。无需先生成文件再编译 RTL。

按[实例导出指南](capacity/README.md)生成驱动、RALF 和 DV 参数。若要核对平台，给导出工具传 `--platform`，它会把平台地址位宽和拓扑与实例比对。下方独立的 `check.py` 命令专用于默认的 33 位窗口。带容量的工程使用导出目录内同一组文件，避免使用默认 DMA 地址。

## 设计接线

1. 先读 [AXI4](../docs/spec/axi4-bridge.md)、[DMA](../docs/spec/axi-dma.md) 和 [ring49](../docs/spec/ring49.md) 契约。以包根为工作目录，按[核心清单](../rtl/axi4/axi4_ring_dma.f)顺序编译全部文件。桥内节点 0、1、2 已连接。业务节点按 ID 递增串接，最后一跳接回桥。NODES 取 4..63，ID_WIDTH 取 1..16，NODES 表示编号上界，允许缺号。
2. 默认配置复制 [示例](example.json) 到自己的工程，填写实际地址、节点和等待关系。按[预检说明](../verification/integration/policy/README.md)检查平台，并从同一份清单生成 SV 和 C 常量。构建遇到非零退出码立即停止。示例系统地址和超时参数均可替换。所有地址为字节地址，DMA 的 RING_WORD 为字地址。
3. 按[复位说明](../verification/integration/reset/README.md)接入 [ring_reset](ring_reset.sv) 或平台等效机制。四路清除需独立运行，确保旧响应无法进入下一轮。全环复位不会回滚对外写入。复位请求边沿仍可能提交旧事务。先隔离新流量，禁止只复位部分节点。
4. 设备根据本地完成条件给出 ACK。禁止等待同队列后方请求。超时默认关闭，参数启用后的 Memory 隔离、错误码和复位恢复见 ring49 规格。DDR 等待不受该参数限制。互连须检查完整 CPU 窗口，保留减基址后的全部局部地址位，默认 33 位。完整处理 AW/W 分离和未命中应答。M0/M1 分别限于批准的 DDR 路由，可复用平台能力或单独编译 [ring_dma_route](ring_dma_route.sv)。两个接入模块均在核心清单以外。路由逻辑用于互连内部，地址与 VALID 至 READY 有组合路径。若另行引出 AXI 边界，须通过寄存切片或带寄存边界的互连，重新核对周期和时序。
5. [C11 驱动](../sw/driver.md)由平台提供锁、带错误返回的有序 MMIO、缓存维护和复位清旧确认。ISR 不能抢先清除提交方的事件。每个通道仅一个长期上下文。只允许物理接入且授权的目标。若 CPU 访问会永久阻塞，还需环外的监控、复位与恢复路径。任何部分完成都先保存诊断和核对目标，禁止自动重放。
6. 默认配置接入 [RALF](../ral/ring_dma.ralf) 时核对两处基址、18 个寄存器的偏移和字段语义。示例用 [AWK](../verification/ip_review/integration/registers.awk) 解析当前项目格式，并在两通道做 36 次前门复位读和读写测试。没有通用 RALF 转换或寄存器后门依赖。

```sh
python3 integration/check.py integration/example.json --sv config.svh
python3 integration/check.py integration/example.json --c soc.h
```

## 集成验收

[消费端](../verification/ip_review/integration/consumer.sv)与[主机](../verification/ip_review/integration/host.cpp)演示单拍 CPU、真实桥、一个独立业务节点和可控 DDR 应答器。三种配置为 4/1、5/4、63/16。每个环实际有四个节点。测试覆盖 33 位寻址、直接和列表双向搬运、IRQ、越窗拒绝、AW/W 错开、部分写和清旧。示例的 CPU 主机在整个事务中保持地址，缓存模型一致，两个 DDR 应答器只服务脚本列出的突发。量产互连须自行锁定写路由到 WLAST，处理未命中，复验实际缓存和独占行为。

评估 [端口表](../verification/ip_review/lab/ports.tsv) 和[时序模板](../verification/ip_review/lab/constraints.tcl)，按目标库和 SoC 给出时钟、偏差及每个输入输出组的最小和最大预算。同步复位也要约束。可用 `python3 verification/ip_review/lab/ports.py map.json 4 33` 对照 Yosys 顶层端口，后两个参数依次为 ID_WIDTH 和 AXI_BITS，默认值分别为 4 和 33。模板不提供工艺延迟或默认豁免。

发布前逐项归档目标 SoC 的可追踪证据。至少包含实际清旧与停钟方案、等待图与真实互连接线的比对、所有地址别名和越窗拒绝、OS 缓存和并发恢复实测、目标库 STA。合同需要 VIP 时另附正常授权运行结果。单凭清单、独立冒烟或通用门级深度不足以签核上述条件。
