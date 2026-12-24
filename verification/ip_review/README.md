# 独立 IP 评审实验

[评审与改进顺序](../../docs/handoffs/ip-review-19af71f.md)以 `19af71fdbf05d5aacbfe0fd38df83b4acfe36add` 为生产 RTL 基线。所有方案都在临时目录生成。原型是实验工具，不进入交付 RTL 清单。时序数字以 DUT 的上升沿计，仿真器运行时间没有用于推算频率。

新版本已将 min4 合入生产 RTL。历史原型、base 和 timeout 的 UVMF 入口固定读取评审基线。性能脚本在当前 RTL 上调低上限，比较结果数据。包内消费端已加入接入保护和驱动，见[接入指南](../../integration/README.md)。公开版用[参考 RTL](../reference/README.md)恢复原型输入。其余测试默认运行当前版本。

## 复验入口

在项目根执行。使用独立空目录，保留构建、退出码和日志。依赖 Bash、GNU 工具、uv、GNU patch、C++17、Verilator 5.052、Yosys 0.52、YoWASP Yosys 0.72.0.0.post1310 及 Tcl。VCS 单独列出。路径含空格时部分上游工具对文件清单的解析未经验证。

```bash
set -euo pipefail
out=$(mktemp -d)
review=verification/ip_review
lab=$review/lab
bash "$review/integration/run.sh"
bash "$review/perf/run.sh" "$out/perf"
REPEATS=3 JOBS=3 bash "$lab/measure.sh" "$out/rtl" | tee "$out/synthesis.log"
bash "$lab/test.sh" "$out/rtl" base start range low33 min4 parallel bitmap watch
READER_VARIANT="$out/rtl/last/rtl/axi_dma/axi_ring_reader.sv" \
    bash "$review/fault/run.sh" "$out/fault"
bash "$lab/activity.sh" "$out/rtl"
uv run --no-project python -B "$lab/ports.py" "$out/rtl/base/map-1/map.json"
tclsh "$lab/check_groups.tcl"
uv run --no-project python -B "$lab/predicates.py" "$out/rtl"
bash "$lab/prove.sh" "$out/rtl"
bash verification/axi_formal/fsm.sh "$out/fsm"
bash verification/formal/run.sh rtl/node_biu.sv packet
bash verification/timeout/formal.sh
bash verification/timeout/run.sh
```

按 [UVMF 回归说明](../uvmf/README.md)配置 VCS、UVM 1.2 及 `UVMF_HOME` 后，在同一 shell 执行下列命令。只运行 pins 及其变异检查，不加载 SVT。

```bash
bash "$lab/uvmf.sh" "$out/rtl"
bash verification/uvmf/negative.sh
```

## 怎样查证

| 入口 | 记录和边界 |
| --- | --- |
| [独立接入](integration/README.md) | [三种配置及反例](results/integration.txt)。物理环均为四节点，消费端与生产 RTL 分开打包 |
| [负载与公平性](perf/README.md) | [240 行原始数据](results/loads.csv)，列顺序见 [summary.py](perf/summary.py)，[前缀错误](results/prefix.txt)。可用 `uv run --no-project python -B verification/ip_review/perf/summary.py verification/ip_review/results/loads.csv` 重算 |
| [故障与恢复](fault/README.md) | [逐沿记录](results/faults.txt)。违约用例保留原始和诊断失败码，重跑产生 VCD。保存事件文本时去掉了机器绝对路径 |
| [原型生成](lab/variants.py) | [33 次综合](results/synth.csv)，[交易和告警](results/transactions.txt)。`cap1/cap4` 在原评审版本与性能实验逐文件匹配，`last` 与故障实验使用同一 reader |
| [翻转与扇出](lab/activity.py) | [回放结果](results/activity.txt)。仅计每个已稳定样本相对前一稳定样本的门输出位变化。排除常量扇出。门数按 IN 的 `planned_words` 反向组合锥统计，遇到剩余字节、DDR 地址和环地址即停止 |
| [形式检查](lab/prove.sh) | [提取表达式](lab/predicates.py)在本基线直接比较两种重排和两种完整范围判断。整机使用既有 `d4972ee` 公共参考，`base/min4/parallel` 分别做复位见证、基例、输出及归纳检查 |
| [端口清单](lab/ports.tsv) | [方向与位宽](lab/ports.py)按 Yosys JSON 核对，可传第二个参数 ID_WIDTH，默认 4。[约束模板](lab/constraints.tcl)使用由 `方向 组名` 二元列表索引的 Tcl 字典。[模拟检查](lab/check_groups.tcl)用虚拟数字验证调用和漏组检出，未调用 STA |

## 实验细节

- [访问用例](lab/access.cpp)使用确定性 seed 184，禁用随机停顿。每版 8 个双向地址边界用例、4 个描述符用例、1 个回指用例、2 个配置交错用例。每例独立仿真上下文。`base/min4/parallel` 预期相同，另三版按各自策略检查。`loopback` 对一笔 AW/W 进行寄存式转送。使用总线模型先完成实际从口写，再用该响应释放 B。测试模型的 DDR 日志镜像不代表实际芯片同时写 DDR。
- `start` 检查列表基址和每次 PLAN 的高 32 位。`range` 另检查 65 位开区间终点。`low33` 仅在示例窗口 `[0x1_0000_0000, 0x2_0000_0000)` 和现有长度限制下利用第 32 位回绕与低位非零判越界。检查同时受原有长度、对齐和列表项数约束。原型复用 INVALID，尚无单独错误码。
- `min4` 将两种页余量各自饱和到八个字，先取页界最小值再与剩余长度比较。`parallel` 同时判断长度是否小于等于两种页余量。原始 `RING_ASSERT` 的完整页余量计算独立保留。形式检查包括未对齐和零长度输入。实际功耗还取决于毛刺、时钟树、布线、负载和工艺。
- [诊断用例](lab/diagnostic.cpp)向节点 0 的输入注入单比特错误，检查节点位图和原有汇总。`watch` 为 AR/R/AW/W/B 各设 6 位饱和计数和 1 位粘滞指示。分别独占等待 80 拍，核对第 64 拍、握手恢复、IRQ 和复位清除。它只观测连续的单通道等待，不是整笔任务看门狗。没有为位图与告警指定产品接线。
