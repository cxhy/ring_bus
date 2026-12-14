# ring_bus 硬件经验库

本项目在 `hardware-knowledge/` 保存原则、案例、审核依据和发布清单。两个技能和工具都在项目内，无需另装。以下命令从项目根目录运行。脚本用 uv 启动 Python 3.12，只依赖标准库。

在[硬件设计原则索引](design-principles.md)按编号查看正文、依据和复现案例。[第一版本地试用](design-principles.md#第一版本地试用)的 21 条按下方命令查询。用 `./hardware-knowledge/knowledge.py status` 区分本地试用、正式生效和待复核等状态。

试点期间由 `ring_bus` 自己的 Git 仓库保存版本。在项目根目录运行 `git log --oneline -- hardware-knowledge/` 查看变更。用 `git log -p -- hardware-knowledge/principles/RTL-08/` 追溯单条原则及其案例。提交只记录版本，生效仍需[工程师审核与发布](#复现与审核)。

## 查询已生效原则

```bash
kb=./hardware-knowledge/knowledge.py
"$kb" read 通用硬件设计哲学 仲裁 反压
"$kb" list
```

日常 RTL 设计与评审用 [hardware-principles](../.agents/skills/hardware-principles/SKILL.md)。保留通用标签，把“仲裁 反压”换成当前任务的主题或编号。`read` 按 ID、标题或标签匹配任一词，返回等级、适用条件、规则与例外。用 `list` 核对专项覆盖范围。查询失败时报告错误。两条命令都过滤暂停、替代和归档项。直接读生成文件会绕过过滤。

## 长期维护

在项目根目录用 `bd show ring_bus-y9h` 查看阶段结论和后续工作。真实 RTL 任务中，若某条原则改变了设计决定、造成误判或遗漏了风险，在原任务中记下原则 ID、版本、当时的判断和可复查的证据位置。用 `bd dep relate ring_bus-y9h <工单ID>` 关联原任务。

同类问题优先[补充案例](#新建候选或补充案例)。需要独立跟进的修订、[复核与退出](#复核与退出)或[效果评估](design-principles.md#如何判断一条原则值得保留)，在长期工单下建子任务。结论和证据记在子任务中，验收后只关闭该子任务。

## 新建候选或补充案例

维护时用 `$maintain-hardware-knowledge`。先运行 `"$kb" status` 查重。同一失效模式优先补案例。以下示例会写入本地库，已有目录不会被覆盖。

```bash
"$kb" new RTL-FIFO-WRAP functional
"$kb" case RTL-FIFO-WRAP depth-three
```

从项目根目录或子目录运行写命令。`new` 和 `case` 都把来源记为 `ring_bus`。每条原则用稳定的 ID 命名目录。按下表填写 `principles/<ID>/` 中的材料。

| 文件 | 内容 |
| --- | --- |
| `principle.toml` | `title`、`topics`、`level`、`applies`、`rule`、`exceptions` 构成公开正文。`level` 选 `MUST`、`SHOULD` 或 `MAY`。无例外时明写“无”。 |
| 同一文件的依据字段 | `source` 填可回查的工单、源码版本或文献章节。`evidence` 只列本次采用的案例，如 `["ring_bus/depth-three"]`。 |
| `rationale.md` | 解释失效原因、设计模式与适用边界，标明原始材料的位置。 |
| `cases/ring_bus/<案例>/README.md` | 记录前提、来源、输入、工具版本、运行方式、预期与实测。 |
| 案例目录的 `run.sh` | 检查预期，结果不符或工具失败时返回非零。案例应能单独复现。 |

仅保留最小输入和可追溯的依据。排除凭据、整套源码、对话全文和大波形。未选入 `evidence` 的新案例不改变已审核的版本。

## 复现与审核

按 `kind` 准备证据。材料不足的条目保留为候选。

| 类型 | 最小证据 |
| --- | --- |
| `functional` | 可执行的反例与对照，或能区分正确和错误行为的形式属性及运行入口。 |
| `ppa` | 在相同工具、工艺、输入和约束下做对照实验。记录指标、单位、阈值及适用范围，用脚本检查结果。 |
| `practice` | 工程维护经验需提供原始依据、正反例和判断理由。功能或 PPA 结论仍须复现。 |

1. 先审阅案例脚本、依赖和工具授权。`verify` 会清除旧验证摘要，在临时副本中执行所选案例的 `bash run.sh`。临时目录不隔离脚本权限。日常查询、构建与检查不会执行案例。
2. 例如，阅读 [RTL-08 的依据](principles/RTL-08/rationale.md)和[反压案例复现说明](principles/RTL-08/cases/ring_bus/grant-switch/README.md)，再用 Verilator 5.052 运行 `"$kb" verify RTL-08`。该案例用假设接口演示错误重选，不能据此判定产品存在缺陷。
3. 验证成功后，`verified.sha256` 绑定该 ID 的正文、依据和所选案例。工程师核实来源、判据、结论、等级及例外。工具只能检查格式、退出码与版本一致性。
4. 工程师明确批准该版本后，在条目目录写 `approval.toml`。`reviewer` 填实际批准人，`record` 填原始决定位置，`revision` 填本次审核的 64 位十六进制摘要。三项均为 TOML 字符串。可选填 `review_on = "2027-06-01"` 指定复核日。验证通过不能代替人工批准。
5. 检查发布范围后运行 `"$kb" build` 和 `"$kb" check`。旧批准不能发布已改动的版本。构建失败保留上一次清单。将条目、摘要、批准记录和生成的 `generated/principles.json` 一起纳入项目版本管理。

仅获本项目试用授权时，在 `approval.toml` 中加 `scope = "ring_bus-trial"`，并在 `record` 指向具体授权记录。`status` 将其标为“本地试用”。试用沿用同一套版本校验和退出机制，日常查询不输出审批信息。

## 复核与退出

`"$kb" status` 只读。到期、缺失依据或批准、普通复现失败、摘要不一致时，仅提示复核。原发布版本仍可查阅。保留原批准记录，正式退出使用 `retire`。

### 复现反例

`challenge` 检验原则本身。违反原则的实现出现故障，不能证明原则错误。

1. 用 `case` 新建独立案例，勿加入当前 `evidence`。在案例目录写 `counterexample.toml`。用字符串字段 `revision`、`scope`、`reason` 记录被质疑版本的批准摘要、适用依据和反驳理由。
2. 让 `run.sh` 执行独立对照和实验。反例成立时，脚本成功退出并依据本次实测写 `verdict.json`。其中 `verdict` 为 `"refuted"`，`control_passed` 为布尔值 `true`，`expected` 与 `observed` 为不同的非空字符串。禁止预置判定文件。
3. 核对适用条件、例外、对照和脚本后，运行 `"$kb" challenge 原则ID ring_bus/案例名`。默认超时 300 秒，可用 `--timeout` 指定秒数。仅当版本、对照和实测全部符合时自动暂停。证据不足或运行失败只提示复核。

### 执行工程师的裁决

仅在工程师明确决定后，填写实际 ID、批准人、原始记录位置和理由，按需执行一条命令。

```bash
"$kb" resume "$id" --reviewer "$reviewer" --record "$record" --reason "$reason"
"$kb" retire "$id" --reviewer "$reviewer" --record "$record" --reason "$reason"
"$kb" retire "$id" --replacement "$other_id" --reviewer "$reviewer" --record "$record" --reason "$reason"
```

- `resume` 只恢复暂停项。先解释反例或修正原则。若内容改变，重新验证并取得批准。工具重跑支持案例，成功后才恢复。同一版本已裁决的相同反例不会再次暂停。反例改变或缺失时，`status` 会提示复核。
- 归档和替代会保留 ID、批准与复现依据。替代项须为另一条生效原则。重建不会恢复已归档或已替代的 ID。
- 将 `decisions/<ID>/` 中的裁决与生成清单一起纳入版本管理。即使其他条目阻断构建或清单被回滚，退出记录仍生效。

## 自测

单元测试在临时目录创建独立副本。最后一条命令检查本地清单。

```bash
uv run --no-project --python 3.12 python hardware-knowledge/test_knowledge.py -v
./hardware-knowledge/knowledge.py check
```
