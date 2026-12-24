# 第三方 DV 被动监测与逐流检查

编译 UVM 后编译同目录的 `ring_observer.sv`，上层导入 `ring_observer_pkg`。该文件独立于 UVMF、VIP、DUT 实例路径及激励包。每个子系统使用一套独立实例。监测器不驱动总线，不预测 RAL，也不保存 DDR 镜像。

## 选择实际值与期望值的来源

| 上层已有的资源 | 建议连接 |
| --- | --- |
| 有参考模型，需要引脚事件 | `ring_tap` → `ring_monitor.ap` → 上层 analysis 订阅者。可省略 `ring_scoreboard` |
| 有独立激励计划，需逐流比较 | `mon.ap.connect(sb.actual)`。上层模型在实际事件发生前调用 `sb.predict(...)` |
| 有自己的 VIP 监视器 | 上层适配器把已握手的交易转成 `ring_event`，经 `uvm_analysis_port #(ring_event)` 送往 `sb.actual`。可省略 tap 和 monitor，协议检查和采样覆盖由上层承担 |

同一实例同一流只接一个实际值来源。多个来源共用计分板时，在上层合并、去重并统一发送复位事件。保留独立的期望值来源，例如测试计划、DDR 初值和参考模型。禁止把实际值复制为期望值。

## 接线与配置

在顶层例化 `ring_tap probe(clk)`，对照接口声明用 `assign` 连接全部同名 wire。将 `rst_n` 接到全环公共同步复位，`ring_out` 接在子系统环出口，`link_fault`、`irq[1:0]` 连接子系统输出。设备侧信号只接一个受测节点的寄存器及 Memory 端口，`word_addr` 为 25 位完整字地址，`ack`、`dev_rsp` 对应 Memory 应答。DDR 信号接在 IP 的 M0 读口和 M1 写口，四个 AXI ID 无符号零扩展到 16 位。注意取样点应在互连转换 ID 之前。

```systemverilog
// 顶层完成全部连线后，在 run_test 前按实例发布
uvm_config_db#(virtual ring_tap)::set(null, "uvm_test_top.env.mon", "tap", probe);

// env.build_phase
mon = ring_monitor::type_id::create("mon", this);
sb  = ring_scoreboard::type_id::create("sb", this);
mon.coverage_enabled = 1;
sb.enable = '0;
sb.enable[DDR_AR] = 1;
sb.enable[DDR_R]  = 1;

// env.connect_phase
mon.ap.connect(sb.actual);

// 例如从参考模型预计 M0 发出一次单字读，须在握手前登记
sb.predict(DDR_AR, 64'h2000_0000, 0, 1);
sb.predict(DDR_R, 0, 32'hfeed_ace0, 0, 1, 2'b00);
// 上层启动激励并等待所有预期握手结束后执行
sb.check_empty();
```

配置路径可改成上层任意实例名。`sb.enable[10:0]` 默认全开，示例只由本计分板检查两条流，其余流交给上层。掩码在启动前设置，运行中保持不变。未选流按 `ignored[s]` 计数，仍从 `mon.ap` 发布给全部订阅者。

## 事件编码与采样顺序

`ring_event` 是按值传输的 packed struct，字段依次为 `stream_t stream`、`addr[63:0]`、`data[31:0]`、`beats[8:0]`、`last`、`resp[1:0]`。对应的非阻塞函数为 `sb.predict(stream, addr=0, data=0, beats=0, last=0, resp=0)`。表中未列的字段必须为 0，`beats` 是实际字数。

| 流与编号 | 发布条件 | 有效字段 |
| --- | --- | --- |
| CPU_REQ、IN_REQ、OUT_REQ，0 至 2 | 环出口出现源为 0、1、2 的 REQ 头 | addr 为 `{dst[5:0], word_addr[24:0]}` 零扩展，data 为操作码 0 读或 1 写，beats 为 1 至 8 |
| DEVICE_RD、DEVICE_WR，3、4 | 寄存器使能，或 Memory 使能且 ack 为 1 | addr 为节点内字地址，data 为该字读值或写值，resp 为 Memory 的 dev_rsp，寄存器为 0 |
| DDR_AR、DDR_AW，5、7 | 地址通道握手 | addr 为 DDR 字节地址，beats 为 AxLEN 加 1 |
| DDR_R、DDR_W，6、8 | 每拍数据通道握手 | data 和 last，读还带 RRESP |
| DDR_B，9 | 写应答握手 | resp 为 BRESP |
| PEER_RETURN，10 | 环出口出现其他源的 REQ 头 | 编码与 CPU_REQ 一致，多个外部源合并到同一条流 |
| RESET，11 | 进入全环复位 | 不参与 predict |

在 clk 上升沿读取该沿生效前的值。驱动端可在下降沿准备输入，或在上升沿 NBA 更新下一拍输入，避免与观察器在同一调度区竞争。每流按采样顺序严格比较，跨流独立，AW 与 W 可任意先后。同拍事件在同一仿真时刻同步发布，订阅者的 `write` 不能阻塞。并发激励由上层按实际仲裁规则排好同流期望。不能确定顺序时可用上层支持乱序匹配的检查器订阅 `mon.ap`。

使用第三方 VIP 时，可在适配器内按下面的写法发布一次写数据握手和后续全环复位。`observed_data` 和 `observed_last` 来自 VIP 监视器。期望数据和复位时待取消的 B 应答数由独立的上层参考模型事先登记。

```systemverilog
// 在 env.connect_phase 连接 adapter.ap 与 sb.actual
adapter.ap.connect(sb.actual);
// 在 adapter 内收到 M1 写数据握手时
ap.write('{DDR_W, 0, observed_data, 0, observed_last, 0});
// 在 adapter 内采到后续的全环复位进入沿时
ap.write('{RESET, 0, 0, 0, 0, 0});
```

## 复位、错误与边界

- 初始复位不发布事件。运行中首次采到全环 `rst_n=0` 时清空监测器的在途 DDR 状态并发布一次 RESET，持续低电平期间不重复。上层需保证复位域一致，清除旧应答。已提交的设备或 DDR 写入由上层模型保留。
- 若预期某流在下一次全环复位时剩余 n 项，提前调用一次 `sb.cancel_on_reset(s,n)`，n 必须大于 0。每流默认允许取消 0 项。复位沿核对准确数量并累计 `canceled[s]`。不符报 `RB_CANCEL`。复位后重新预测下一批。TLM 自有来源需遵循同一规则并发送字段全零的 RESET 控制事件（stream 除外）。
- 无期望的实际事件报 `RB_UNEXPECTED`，值不符报 `RB_MISMATCH`，未知事件报 `RB_UNKNOWN`，非法或未选流预测报 `RB_PREDICT`。`check_empty()` 即时检查，`check_phase` 自动再查。残留预测、未使用取消额度或 `predicted != matched + canceled` 报 `RB_PENDING`。各流累计值在 report_phase 输出。用例需自行规定预期活动量、完成等待和超时，空队列本身不能证明场景已执行。
- tap 的五条反压保持断言报 `RB_STALL`。monitor 检查环校验及请求头、设备端口互斥及地址区间、DDR 单笔在途、ID 为 0、对齐、INCR、4 KiB 边界、1 至 8 字、WSTRB、LAST、应答顺序和写传输期间过早的 OUT IRQ。默认期望 link_fault 为 0，可按预先确定的故障时序设置 `mon.expected_link_fault`。该设置保留环校验和请求头检查。使用时保留仿真器 SVA，并将以上错误作为失败处理。
- `mon.observed[s]` 统计所有事件。`mon.coverage_enabled=0` 仅关闭本地 covergroup 采样，默认采样各流和读写突发长度。CPU_REQ 只表示该链路上的请求头，内部被消费的 CSR 访问不会产生此事件。AXI 从口协议、完整环包、外部源区分、超时与端到端完成检查仍由上层 VIP、参考模型或原独立回归负责。
