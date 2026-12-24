# 故障注入与恢复边界

基线 `19af71fdbf05d5aacbfe0fd38df83b4acfe36add`。在项目根执行以下命令。省去 `READER_VARIANT` 可只复现基线和设备超时参数对照。

```bash
out=$(mktemp -d)
uv run --no-project python -B verification/ip_review/lab/variants.py "$out" last
READER_VARIANT="$out/last/rtl/axi_dma/axi_ring_reader.sv" \
    bash verification/ip_review/fault/run.sh "$out/results"
```

Verilator 5.052，`NODES=5`、`ID_WIDTH=4`，实际节点为 0、1、2、3。使用八文件清单和 [axi4_tb](../../axi4/axi4_tb.sv)，仅在临时夹具增加节点 3 独立复位与返回链路异或掩码。通过 [C 接口](../../../sw/ring_dma.h)配置 DMA，跟踪外部握手、已确认设备写、IRQ 与状态寄存器。每例独立启动，定向输入，无随机种子。每个观察场景重复两次并比对事件日志。第 n 个上升沿对应 VCD 的 `(n−0.5) ns`，沿前采样握手，IRQ 和故障标志记录沿后值。该时间轴只用于定位事件。

所有构建保留 `--assert -DRING_ASSERT`。`checked`、`timeout`、`guarded` 分别完成 15、3、4 个观察场景。通过表示观测与预期相符，包含主动复现的风险。另有基线及原型各 3 个 RLAST 违约场景，均要求正常运行先在 reader 的原断言失败。`diagnose_*` 仅用于观察失败后果，用同一二进制收集至多两次断言错误，仍要求精确的报错位置、次数和非零退出码 3。前三类输出见各目录的 `<用例>.log`、`.repeat` 与 `.vcd`，故障诊断另保存 `.rc`。观察窗口内未前进不能推出无界死锁。

## 实测

下表沿号对应 [cases.cpp](cases.cpp) 的同名用例。`P` 为 PROGRESS 字节数。

| 用例 | 注入与对照 | 观测与影响 |
| --- | --- | --- |
| global / local | 第 4 沿 TOKEN 到达节点 3 时仅复位该节点 | 全环复位对照在第 21 沿完成 CPU 读。局部复位后第 6–261 沿无令牌、读结果或故障，第 262 沿全环复位后第 279 沿读成功 |
| read_clean / read_stale | 第 137 沿旧 AR 握手，138 复位，274 新 AR。275 返回同 ID 0 的旧 R，随后保持真 R | 第 281 沿写入 `ba000000`，对照为 `fa000000`。均报告 DONE、P=4，真 R 未握手 |
| write_clean / write_stale | 第 145 沿旧 AW/W 握手，146 复位，290 新 AW/W。291 返回旧 B 的 OKAY，随后保持真 B 的 SLVERR | 旧 B 导致 DONE、P=4，真 B 未握手。干净对照报告 ERROR、错误码 3、P=0 |
| stall / slow | 分别阻塞 DDR AR 和节点 3 设备 ACK，关闭超时 | 第 137–392 或 154–409 沿无 IRQ、无链路错误，可读 BUSY。第 412 沿 AR 或 429 沿设备写握手，均于 436 沿完成 |
| timeout | 节点 3 设置 4 拍超时 | 第 154–157 沿等待 ACK，错误码 7、P=0。恢复 ACK 后下笔 Memory 仍被隔离，CSR 可读。第 444 沿全环复位后写成功 |
| nested / nested_timeout | 违反集成契约，设备 ACK 等待同目标队列后方 CPU 读产生的 CSR 选通 | 第 154 沿设备写等待，CPU 请求同时到达。关闭超时至 401 沿仍无选通，第 402 沿外部强制 ACK 后 417 沿 CPU 读完成。4 拍超时使 DMA 报错 7，CPU 在 169 沿读完 |
| drop / parity | 第 154–157 沿四字已写，159 沿把写回复替换为 IDLE 或翻转奇偶位 | 静默丢失后第 160–415 沿无 IRQ、无故障且可读 BUSY。奇偶错误当沿锁存 link_fault。复位清状态，设备写保留 |
| drain_error / partial | DDR 第 2 拍 SLVERR 或目标第 3 字设备错误 | 前者收完第 4 拍、零提交，码 3。后者第 154、155 沿已提交两字，156 沿报设备错误，码 7。两者 P 均为零 |

## 非法 RLAST 的对照

`guarded` 采用 [last 原型](../lab/variants.py)。对每个读握手比较索引与 ARLEN，将不匹配并入已有读错误累积，仍等待实际 RLAST。对端违约的 6 个用例均保留失败记录。

| 诊断用例 | 基线 | guarded 的 reject 同名用例 |
| --- | --- | --- |
| early | 预先完成一块四字搬运。下一块第 354 沿首字提前结束，366–369 沿写入一个新字和三个旧尾字，DONE、P=16 | 第 354 沿报错 3，无目标写 |
| missing | 第 357 沿第 4 拍缺 LAST，358–613 沿无 IRQ 且可读 BUSY，632 沿补发带 LAST 的第 5 拍后写四字，DONE、P=16 | 同样等待补拍，632 沿报错 3，无目标写 |
| short | 描述符第 121 沿第 3 拍截短，沿用预置的直接模式 LENGTH_BYTES=16，143–146 沿写四字。完整 list 对照第 4 拍指定长度 4，只写一字 | 第 121 沿报错 2，记录描述符地址，未发数据读取 |

若系统需要阻止畸形读突发污染目标，建议评估 last 原型。它不能恢复永久缺失的 LAST，也无法区分复位前的同 ID 旧响应，`guarded/read_stale` 仍复现旧值写入。集成必须执行[全环复位与设备取消](../../../docs/spec/ring49.md)和[总线旧响应清除](../../../docs/spec/axi-dma.md)。禁止让设备应答依赖本目标队列中的后续事务。软件不能只凭 P=0 重放有副作用的访问。
