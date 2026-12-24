# 独立 IP 接入与 min4 实施记录

截至 2026-12-24，按[上轮评审顺序](ip-review-19af71f.md#改进顺序)完成五项 P0 的仓库内实现和验证，再将 min4 合入核心。原始基线 `cc4eb6e`，核心变更 `2f124f5`，实测交付版本 `fe38cd57e2bc465e5c193927cca7c8fe001801a2`。原始开发版本号用于标记历史实验输入。见[实测输出摘录](../../verification/integration/results.txt)和[接入指南](../../integration/README.md)。

**可交付给采用同一时钟、统一复位和受控地址路由的集成方做联调。** 本轮已有核心与参考环境的证据。目标 SoC 的清旧、等待关系、互连译码、缓存与锁仍需在实际系统上确认。原厂 VIP 运行验收和目标工艺签核尚未完成。

## 五项 P0 的结果与使用边界

| 顺序 | 已落地的措施 | 实测和剩余条件 |
| --- | --- | --- |
| 1 全环复位 | [ring_reset](../../integration/ring_reset.sv) 对 CPU、M0、M1、全部设备发起四路清除。上升沿 E 采到 reset_req 后拉低公共复位，桥与节点从 E+1 沿采到低。先等旧确认全低，再请求、等全高、撤请求、等全低才释放 | 无保护的基线局部复位后第 6 至 261 沿无令牌，旧 R 和旧 B 均可使新任务 DONE。新消费端分别保留两种旧回复 256 拍，未释放复位，撤销后新任务通过。控制器 PDR 和四态 X 负例通过。实际清旧由平台兑现，不能用空闲电平代替。已提交的写不会回滚 |
| 2 反向依赖 | [清单检查](../../integration/check.py) 将队列、CSR、设备 ACK、互连资源、DDR 和复位依赖组成等待图。接入示例由本地读写使能独立产生 ACK | [反例与对照](../../verification/ip_review/fault/cases.cpp)中第 154 沿同目标 CPU 请求到达，原闭环需第 402 沿外力解开。独立应答在第 154 至 157 沿提交四字，第 169 沿 CPU 完成，DMA 进度 16。T=0、4 均成立。依靠 T=4 打断闭环也能完成 CPU 读，但 DMA 报 7。默认 T 保持 0。清单无法识别未声明的依赖 |
| 3 地址与路由 | 同一份 [JSON](../../integration/example.json) 生成 SV 参数和 C 常量。保留完整 33 位局部地址。[互连内部路由](../../integration/ring_dma_route.sv) 用 65 位末字节检查两个 DMA 口的每个突发。拒绝读返回足拍零数据和 DECERR，拒绝写收完 W 才回 DECERR | 真实桥访问节点 62 成功，截断对照误到缺号 30。两方向表外取表及数据越窗、回指自身均被拒，DDR 无请求。另有 6,912 对并发试验，覆盖非整页窗口、溢出、反压、复位及不同 AW/W 次序。平台须检查所有别名与二次翻译。OUT 被拒之前可能已经读取源，先前合法突发仍可生效 |
| 4 软件独占 | [C11 驱动](../../sw/driver.md) 每通道一个上下文，检查整表、整项、授权窗口及实际节点。锁覆盖配置至诊断回读。发布数据、屏障、采集错误、同步目标、W1C 对应独立步骤。未确认时隔离并保留上下文 | 真实桥直接和列表双向各 32 字节通过。第三字故障时前两字已写，进度 0，错误码 7。超时重提被阻止，清旧后允许恢复。独立评审发现非法调用可能残留旧 DONE，已复现并修正，见 `168efae`。真实缓存、跨通道别名及 MMIO 超时需按 OS 和平台验证 |
| 5 独立包 | [打包器](../../integration/package.py) 固定八个生产文件及顺序、接入模块、寄存器定义、驱动和消费端，记录提交号与 SHA-256。运行环境只需公开工具。开发回归使用正常授权路径 | [打包自测](../../verification/integration/package.sh) 两次归档逐字节一致，空环境解包，4/1、5/4、63/16 各通过 171 次 CPU 访问、36 个 CSR 复位读取和两路 IRQ 清除。每组四个物理节点，常规场景 3,278 拍。另检出摘要漂移、漏文件、头文件偏移漂移及四种非法参数 |

打包自测先核对收到的归档，再故意修改解包副本的 C 头文件。日志中的 `sw/ring_dma.h: FAILED` 是此负例的预期检出。还原副本后，冒烟前后两次完整校验均通过。

上表是接入层与驱动的保护范围。核心文件清单、顶层端口、地址映射和寄存器均保持不变。平台已有同等复位与路由机制时无需重复例化。未增加自动重试、令牌重生、局部复位、固定片内地址窗或新的 RLAST 容错策略。

## 硬件设计质量

[分块计算](../../rtl/axi_dma/axi_ring_channel.sv)每个通道保留独立组合逻辑，剩余长度、DDR 页余量、环页余量先分别饱和到 8 字。只有到达页尾最后 8 字才需用低三位计算余量。四位足以表示 0 至 8。PLAN 上升沿采样，沿后更新 block_words。保留完整的 11 位和 13 位页余量断言。

| 统计范围 | FF | 组合单元 | 其中 MUX | 最长逻辑级数 |
| --- | ---: | ---: | ---: | ---: |
| 核心基线 | 3,445 | 18,021 | 6,388 | 48 |
| 核心 min4 | 3,445 | 17,713 | 6,404 | 46 |
| 同口径变化 | 0 | −308 | +16 | −2 |

[同条件综合](../../verification/axi_formal/resource/measure.sh)使用 NODES=5、ID_WIDTH=4、YoWASP Yosys 0.72.0.0.post1310、read_slang、flatten、noabc。组合单元减少 1.71%。最长路径从 OUT 的 remaining[6] 到 block_words[3]，转至 IN 节点 ring_out[27] 到 OUT 的 pending。共 42 个输入端口、42 个输出端口，端口方向和宽度比对通过。未提供目标库或平台时序预算，不能据此推算频率、功耗或工艺面积。

另用 Yosys 0.52 对可选接入模块分开执行 synth -flatten -noabc。复位模块为 3 FF、37 个组合单元、8 级。示例 M0 与 M1 均用 0x100000000 至 0x2ffffffff 的闭区间，路由逻辑为 13 FF、1,341 个组合单元、40 级。该成本单列，不能用核心节省的 308 个单元抵消。优先复用互连现有检查。参考路由含地址到 READY 及 AWVALID 到 WREADY 的组合路径，仅适用于互连内部配合当前主口。独立引出 AXI 时须注册隔离并重新评估周期。

| 要求 | 判断及依据 |
| --- | --- |
| H-01、H-05、RTL-02 | 符合。上升沿采样与生效周期明确，核心逐拍等价，参考复位的等待与重入单独覆盖 |
| H-02、H-03、RTL-07 | 符合。复位由单一状态机控制。清除前保持在途响应的对照、路由拒绝与成功计数、部分提交和阻止重放均有验收 |
| RTL-05 | 符合。组合 SAT 比较包括非法输入。地址检查覆盖高位别名、末端溢出和跨窗，采用 65 位末地址 |
| RTL-08 | 符合。停顿时核心输出等价，路由单测检查拒绝拍数、LAST、应答稳定及背压。复位取消另计 |
| H-04、RTL-12 | 已比较组合深度与端点。工艺时序证据不足，接入逻辑必须纳入平台 STA |
| RTL-13 | 符合。IN、OUT 保留独立计算，双向并发和读口争用数据逐样本一致 |
| RTL-14 | 符合所测配置。三种合法参数和四种非法参数实测。未穷举所有参数组合 |
| RTL-15 | 符合。原断言保留，PDR、归纳与反例均运行，协议条件见下表 |

## 交叉验证

| 方法 | 结果和证明边界 |
| --- | --- |
| [整机等价](../../verification/axi_formal/resource/equiv.sh) | 以原始 `cc4eb6e8563d12ebd4840c25b3082b40f7dac617` 直接对照，复位见证、基例、42 个输出和归纳步通过。独立 Z3 复核归纳步为 unsat。5/4 配置，首沿复位，无复位存储对应初值相同。基例建立两份状态对应关系 related 与参考不变量 guards，在其成立时证明输出相同，再证明下一步保持两项关系。未新增外部激励限制。结论限复位后可达的二态行为，未覆盖任意独立初态 |
| [原有断言和 FSM](../../verification/axi_formal/fsm.md) | 读写器仍按原 21 步及既有假设验证。状态与分支 7 项证明、4 项见证。57 条状态弧、117 个分支必要条件无新增假设，另 2 项依赖合法 RLAST。错误 LAST 的第五拍反例仍可触发 |
| Verilator 5.052 | 从口独立 5,120 组。AXI4 的 ID_WIDTH=1、4、16 各 128 个种子，DMA 256 个种子、双通道各 65,535 项列表，两套综合网表各 5 个种子。36 个 RALF 寄存器前后门对照通过 |
| 负载与故障 | [实测数据](../../verification/ip_review/results/loads.csv) 240 行及[部分失败前缀](../../verification/ip_review/results/prefix.txt) 15 行与基线逐字节相同。20 个故障或对照检查符合预期，另有早、缺、短 RLAST 三例仍在原始 reader 第 65 行断言失败 |
| VCS W-2024.09-SP1、UVMF pins | 两版分别运行 T=0 和 1024，种子 1、184、2026、42、65535。候选 10 次，基线 10 次。11 路计分板、完成时刻、停顿和结果掩码逐种子相同，UVM 警告、错误、致命错误均为 0。6 个变异全部检出 |
| 原始分支 | 两个 T 配置分别从 529/648 变为 537/656。表达式重排使插桩分母改变，仍有 119 个未命中，未加豁免。校验码与向量编号的对应关系见[解析工具](../../verification/axi_formal/branches.py) |
| 原厂 SVT | 两版均在 seed 1 的首笔 DUT 事务前退出，其余四个种子未运行，未通过运行验收 |

## 复验命令

在项目根目录运行。打包器读取已提交文件，当前归档名和摘要随公开提交变化。历史对照使用[随附参考 RTL](../../verification/reference/README.md)。

```bash
set -euo pipefail
d=$(mktemp -d)
ref=pre-min4
bash verification/integration/package.sh "$d/dist"
bash verification/axi_formal/resource/equiv.sh "$d/equiv" . "$ref"
bash verification/axi_formal/resource/step.sh "$d/equiv"
bash verification/axi_formal/fsm.sh "$d/fsm"
bash verification/axi_formal/resource/measure.sh "$d/new"
bash verification/reference/restore.sh "$ref" "$d/baseline"
mkdir -p "$d/baseline/verification/axi_formal/resource"
cp verification/axi_formal/resource/measure.sh "$d/baseline/verification/axi_formal/resource/"
bash "$d/baseline/verification/axi_formal/resource/measure.sh" "$d/old"
SEED="$(seq -s ' ' 1 128)" bash verification/axi4/check.sh
SEED="$(seq -s ' ' 1 256)" bash verification/axi_dma/check.sh
bash verification/ip_review/fault/run.sh "$d/fault"
bash verification/ip_review/perf/run.sh "$d/perf"
cmp "$d/perf/data.csv" verification/ip_review/results/loads.csv
cmp "$d/perf/prefix.log" verification/ip_review/results/prefix.txt
```

VCS 环境按 [UVMF 回归说明](../../verification/uvmf/README.md)配置。在两版分别运行相同的 pins 命令。每个 T 用 [compare.py](../../verification/axi_formal/resource/compare.py) 比较两次输出目录。
