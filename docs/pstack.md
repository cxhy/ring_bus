# ring_bus 的 Codex 本地试点

本项目使用 [Michael Denyer 维护的 pstack-claude](https://github.com/michael-denyer/pstack-claude) 。安装后可在 `vendor/pstack/skills/poteto-mode/references/codex-tools.md` 查看 Codex 适配说明。试点使用项目内的技能和启动 Hook。保留软件设计原则，纯软件和 UVM 任务沿用各自流程。用户级插件安装与跨项目共享等到试点结束后再评估。

## 从项目根启动

已有可用快照时直接执行第二条。首次恢复需要 Git 和网络，校验使用 Bash、flock、tar、jq 与 Node.js，可用 nvm 选择 Node.js 版本。

```bash
bash tools/pstack.sh install
bash tools/pstack.sh verify
codex
```

本机现有的 Codex 配置识别 `.ring-bus-root` 和 `.git`。新会话中从项目根或子目录检查 `/skills`，确认 `pstack:poteto-mode`、`hardware-principles` 和 `maintain-hardware-knowledge` 均仅有一个项目入口。若环境无法识别项目边界，先核对实际加载范围，避免误用母板技能。

在可信项目中用 `/hooks` 查看 [SessionStart](../.codex/hooks.json) 的来源和命令。Codex 需要使用者信任后才执行。该命令从会话目录向上定位 `.ring-bus-root`，只为这次调用指定本地插件目录和 `.codex/`，运行上游启动脚本并提示任务分流。它不会复现案例、加载硬件原始材料或发布原则。Hook 未启用时按 [AGENTS.md](../AGENTS.md) 直接进入 `$pstack:poteto-mode`。不要在试点中运行写入用户配置的安装或模型设置命令。

## RTL 评审

启动 Hook 只提示分流。`$pstack:poteto-mode` 处理可综合 RTL 的功能开发、修复和重构时，按[项目 RTL Playbook](../.agents/playbooks/rtl.md) 在上游流程的指定步骤调用 [hardware-principles](../.agents/skills/hardware-principles/SKILL.md)。直接调用 Architect、Arena 或 Interrogate 时由 [AGENTS.md](../AGENTS.md) 引导执行同一流程。

1. 选方案前，主会话查询通用原则和相关专项。下方命令以仲裁和反压为例。第一版会命中 H-01 至 H-05 和 RTL-04、08、12、16。若任务还约定了接口延迟，补查“周期契约”。
2. 按适用条件和例外筛选。将同一组精炼要求和可观察的验收点交给实现者与独立评审者。
3. 交付前复查生效版本。单列“硬件设计质量”，适用的 MUST 违反或证据不足时，该维度不能通过。执行者负责判断，流程校验脚本只检查引用关系。

```bash
./hardware-knowledge/knowledge.py read 通用硬件设计哲学 仲裁 反压
./hardware-knowledge/knowledge.py read RTL-02
```

日常查阅只用项目内的 `./hardware-knowledge/knowledge.py list` 和 `read`。维护与复现遵循[本地经验库说明](../hardware-knowledge/README.md)。两个硬件技能是独立目录，母板批量链接工具会报告同名冲突并保留它们。对其他项目维护共享链接时，按项目名选择，跳过 `ring_bus`。本地修订不自动回写母板。

## 更新和回退

`readlink vendor/pstack` 显示锁定的提交。保留此相对链接和 `.agents/skills/` 下各入口，快照与许可证按提交缓存在项目内的 `vendor/.pstack/`。新检出和独立工作树各自执行一次 `install`。自定义内容位于快照之外。

1. 运行 `bash tools/pstack.sh check` 比较锁定提交和上游 `main`。核对差异，尤其是 Hook、工具映射、许可与步骤变更。
2. 用 `bash tools/pstack.sh update <完整提交号>` 切换到核对过的版本。省略提交号时取最新的上游 `main`。安装器检查项目扩展和同名冲突后才切换链接。引用失效时核对上游含义再修订本地 Playbook。可用同一命令指定此前的 Denyer 提交回退。
3. 运行下方检查。再开一个会话核对启动提示是否只出现一次，复查 `/hooks` 的信任状态。中断后可重跑 `install` 修复缺失的链接。

```bash
bash tools/test_pstack.sh
uv run --no-project --python 3.12 python hardware-knowledge/test_knowledge.py -v
./hardware-knowledge/knowledge.py check
```

第一条使用隔离副本，检查重复安装、子目录启动、步骤失配、技能重名、链接增删和回退。它直接调用 Hook 命令，实际信任与加载范围仍由 Codex 决定。
