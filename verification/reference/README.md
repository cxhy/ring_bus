# 还原形式验证与 IP 评审的参考 RTL

在项目根目录运行下列命令。需要 Bash、GNU coreutils 和 GNU patch。输出目录必须尚未创建，脚本只在该目录中修改副本。

```bash
work=$(mktemp -d)
bash verification/reference/restore.sh pre-j "$work/channel"
bash verification/reference/restore.sh pre-csr "$work/csr"
bash verification/reference/restore.sh pre-min4 "$work/block"
```

| 输入名 | 对应的历史设计 | 复验入口 |
| --- | --- | --- |
| `pre-j` | DMA 通道的描述符地址、DDR 越界和地址推进改为分段计算前的版本，公开提交 `edc126b` | [通道优化前后整机等价](../axi_formal/resource/equiv.sh) |
| `pre-csr` | 桥内两个 DMA 节点缩减 CSR 缓冲之前的版本，开发记录标识为 `d4972ee` | [整机等价](../axi_formal/resource/equiv.sh)默认参考，另有[通用节点检查](../axi_formal/resource/node.sh) |
| `pre-min4` | 分块计算改用四位之前的版本，`19af71f` 与 `cc4eb6e` 的八个 RTL 文件相同 | [独立 IP 对照实验](../ip_review/README.md)、[分块等价](../../docs/handoffs/ip-p0-min4.md#复验命令) |

开发记录中的短版本号用于标识当时的输入。公开检出无需这些 Git 对象。脚本先用 `pre-j.patch` 还原 `edc126b`，再按需应用 `pre-csr.patch` 或 `pre-min4.patch`。每一步都对八个源文件和编译清单逐一校验 SHA-256。生产文件变化可能导致还原失败，需先确认参考输入的来源，不能直接按失败输出更新摘要。补丁不加入综合清单。

整机等价也可在第三个参数传入本地已有的完整 Git 提交号。例如，以下命令用参考版的可达状态谓词比较通道优化前后的输出，并用 Z3 复核归纳步。要与四位分块修改前的版本比较，把 `pre-j` 换成 `pre-min4`。

```bash
work=$(mktemp -d)
bash verification/axi_formal/resource/equiv.sh "$work/proof" . pre-j
bash verification/axi_formal/resource/step.sh "$work/proof"
```
