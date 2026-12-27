# ring_bus 验证快照

本页记录 `5e8b34b9e4d40aaf8a4f825a4e1ea71a275150de` 的测试结果。首页徽章对应这次快照。可在[原始计数](status/results.json)中查看测试输入的 SHA-256、每个种子的检查次数、各 RTL 文件的插桩点和各实例的分支计数。计数对按命中数、总数排列。

## 开源工具复现

在仓库或同版 IP 包根目录，按[首次仿真](user/start.md)准备工具，另需 Python 3.10 以上和与 Verilator 5.052 配套的 `verilator_coverage`。执行

```bash
python3 integration/axi4_coverage.py
```

此命令编译[AXI4 集成回归](../verification/axi4/regression.cpp)，保留 `RING_ASSERT` 和所有原有检查，只在临时副本成功退出前写入计数。种子 301、302、303 应分别输出 `PASS axi4`，随后输出一行 JSON。若运行失败，先核对工具版本和[集成检查](user/verify.md)。

| Verilator 5.052 | 命中 / 总数 | 口径 |
| --- | ---: | --- |
| AXI4 回归 | 3 / 3 | 每个种子均须成功结束并报告匹配的 ID 位宽与种子 |
| line 插桩点 | 317 / 454 | 合并三个种子，有执行即命中 |
| branch 插桩点 | 490 / 718 | 按原始插桩点计数，保留同一行上的多个分支 |

统计范围为生产清单内有插桩的 RTL，含示例中的业务节点，排除测试顶层。参数为 `NODES=5`、`ID_WIDTH=4`，节点 3 接入，4 缺号。使用默认 8 GiB 布局。纯连线或编译期常量可能没有计数点。不同工具及层次的分子和分母不可合并。

完整仓库的 `bash verification/integration/ci.sh` 通过了首仿、驱动、路由、容量、IP 与 DV 配对及复位控制器检查。容量枚举为 14 种窗口宽度与 14 种节点容量，含非法组合。直接映射、分页和最大配置分别运行种子 301、302、303。故意引入的 WRAP 地址错误和首拍读数据错误均被检出。独立包按[用户验证指南](user/verify.md)运行对应子集。

## VCS 与 UVMF

VCS W-2024.09-SP1、UVM 1.2、UVMF 2023.4_2。三组分别运行种子 1、184、2026、42、65535。每次都要求实际检查和任务计数非零、UVM_ERROR 与 UVM_FATAL 为零。需要完整仓库及相应的商业工具和授权。

| 激励与配置 | 通过 | 采集范围 |
| --- | ---: | --- |
| pins，设备超时关闭 | 5 / 5 | 单独的 VDB |
| pins，节点 3 超时为 1024 拍 | 5 / 5 | 单独的 VDB |
| AMBA SVT Y-2026.03 | 5 / 5 | 原厂 VIP 事务检查，未计入 pins 覆盖率 |

```bash
COVERAGE=1 SEED="1 184 2026 42 65535" bash verification/uvmf/run.sh pins
TARGET_TIMEOUT=1024 COVERAGE=1 SEED="1 184 2026 42 65535" bash verification/uvmf/run.sh pins
SEED="1 184 2026 42 65535" bash verification/uvmf/run.sh svt
```

代码统计范围为 `rb_top.fixture.dut`，不含外部业务节点。两个配置分别在各自库内合并五个种子。首页的行与分支徽章取第一列。百分比按原始计数计算，未扣除未命中项。

| 指标 | 超时关闭 | 超时 1024 拍 |
| --- | ---: | ---: |
| 行 | 974 / 1123（86.73%） | 974 / 1123（86.73%） |
| 分支向量 | 555 / 678（81.86%） | 555 / 678（81.86%） |
| 翻转 | 15630 / 25058（62.38%） | 15666 / 25058（62.52%） |
| FSM | 110 / 168（65.48%） | 110 / 168（65.48%） |
| 断言实例命中，范围扩大到 `rb_top.fixture` | 77 / 88 | 78 / 88 |

两组 pins 分别命中 `cpu_cg` 16/16、`task_cg` 14/14、`outcome_cg` 20/20、`split_cg` 14/14、`fault_cg` 15/15。79 个已定义分箱均有命中。分箱只衡量测试计划中定义的场景，不能据此推断所有配置、异常组合或用户设备均已验证。未启用条件覆盖率采集。

**尚未解决的覆盖缺口**　URG 文本导出在两组库上均返回 1。以上数字来自 xcov 对 VDB 的完整汇总查询。另按实例逐位合并各种子的原始分支位图，两组都得到 555/678。现有 `verification/axi_formal/branches.py` 拒绝了新版模块结构，123 个未命中向量与历史证明的对应关系尚未确认。保留原始计数，不将历史证明计作本次仿真命中。

## 形式验证与综合边界

- `bash verification/axi_formal/fsm.sh` 在默认配置下证明指定的 57 条 FSM 跳转不可达。分支条件检查覆盖脚本列出的 117 项及依赖 RLAST 契约的 2 项。它们与当前 VDB 的映射仍需复核。
- [复位控制器](../verification/integration/reset/README.md)通过指定性质的 ABC PDR 检查。平台仍需保证旧事务在复位后不会被新请求误采。
- `bash verification/axi_formal/resource/measure.sh` 使用 YoWASP Yosys 0.72.0.0.post1310、read_slang 和默认顶层参数进行通用综合。结构检查通过，无组合强连通分量。未执行目标工艺时序、功耗或全芯片签核。
