# 给节点 3 接一个寄存器和两字 RAM

要把自己的设备接上环，先保留 [`node_biu`](../../rtl/node_biu.sv)，替换它后面的 [`device.sv`](../../examples/node/device.sv)。本例用两个 `node_biu` 单独测试设备，不需要 AXI4 桥。

[查看读写时序与反压示例](#节点读写时序)

## 跑一次读写

按[快速开始](start.md)准备 Verilator，在 IP 根目录运行[示例脚本](../../examples/node/run.sh)。

<!-- check: node -->
```bash
bash examples/node/run.sh
```

终端会打印 RAM 写入时的五个采样沿。成功时最后一行显示复位后的读回值。

```text
PASS node CSR=55 RAM=11/22 hole=denied reset=retained
```

打开[测试台](../../examples/node/tb.sv)。两个节点都设 `NODES=4`，只例化编号 0 和 3。节点 0 的 `ring_out` 接节点 3 的 `ring_in`，节点 3 再接回节点 0。两条链路各 49 位。

`send` 在节点 0 的本地命令口发请求，固定 `cmd_dst=3`。它保持 `cmd_valid` 和命令字段，直到 `clk` 上升沿采到 `cmd_ready=1`。测试台保持 `rsp_ready=1`，`receive` 在 `rsp_valid=1` 的上升沿核对状态和数据。节点 3 只作目标，`cmd_valid` 接 0。

## 先给出权限，再执行读写

`cmd_addr` 是节点内的 25 位字地址，每字 32 位。高 13 位为 0 时选寄存器，否则这 13 位就是 `mem_sel`。低 12 位给出页内字地址。下表的地址和数据都用十进制。

| 字地址 | 设备看到的地址 | 本例允许的操作 |
| --- | --- | --- |
| 5 | `bmi_addr_node=5` | 读写一个配置寄存器，写入 55 |
| 4096 | `mem_sel=1`，`mem_addr=0` | 读写 `ram[0]`，写入 11 |
| 4097 | `mem_sel=1`，`mem_addr=1` | 读写 `ram[1]`，写入 22 |
| 4098 | `mem_sel=1`，`mem_addr=2` | 地址空洞，拒绝读写 |

`device` 用地址组合译码，分别给出寄存器读写权限 `vld_reg_addr`、`vld_reg_wr_addr` 和 Memory 读写权限 `vld_mem_addr`、`vld_mem_wr_addr`。其他地址全部拒绝。不要等读写使能拉高才给权限。目标先逐字检查权限，全部通过才开始访问。检查和执行期间，权限映射须保持稳定。

寄存器只用一个周期。目标拉高 `bmi_wr_node` 后，设备在下一个上升沿写入 `bmi_wr_data_node`。读时在 `bmi_rd_node` 有效期间组合给出 `bmi_rd_data_node`，目标在该周期结束的上升沿采样。两者都不等 `dev_ack`。

## 对照日志，数清 RAM 写入次数

从 4096 开始写两个字，`cmd_len=1` 表示字数减一。`cmd_wdata[31:0]` 放 11，`cmd_wdata[63:32]` 放 22。测试台用设备侧的 `mem_ready` 控制应答。下表从设备首次采到 `bmi_wr=1` 的上升沿开始，五个沿上 `mem_sel` 都是 1。

| 上升沿 | `bmi_wr` | `mem_addr` | `mem_wr_data` | `dev_ack` | 沿后结果 |
| --- | --- | --- | --- | --- | --- |
| E+0 | 1 | 0 | 11 | 0 | 等待 |
| E+1 | 1 | 0 | 11 | 0 | 等待 |
| E+2 | 1 | 0 | 11 | 0 | 等待 |
| E+3 | 1 | 0 | 11 | 1 | `ram[0]` 写入 11 |
| E+4 | 1 | 1 | 22 | 1 | `ram[1]` 写入 22 |

只在同时采到 `bmi_wr && dev_ack` 的上升沿写 RAM。相邻两字可以连续应答，按 `bmi_wr` 的跳变计数会漏掉第二字。读时，目标在 `bmi_rd && dev_ack` 的上升沿采样 `mem_rd_data`。本例的 `dev_rsp` 恒为 0，表示设备应答成功。

## 节点读写时序

[接口参考](interfaces.md)列出端口方向和位宽。接入时先根据设备能否在本周期返回数据选择接口。

| 连接对象 | 接口 | 在 clk 上升沿检查什么 |
| --- | --- | --- |
| 组合读、同步写的 CSR | Register | `bmi_rd_node` 采样读数据，`bmi_wr_node` 提交写入 |
| 同步 RAM 或需要等待的设备 | Memory | 读写使能与 `dev_ack` 同高时完成一个字，检查 `dev_rsp` |
| 主动访问其他节点的模块 | Command / Response | 分别按 `cmd_valid && cmd_ready` 和 `rsp_valid && rsp_ready` 交接 |

### 运行带反压的双节点示例

在仓库或独立 IP 包根目录执行。示例复用上面的设备，另用[时序测试台](../../examples/node/timing.sv)让节点 0 发起访问，节点 3 执行读写。两个节点共用时钟和低有效同步复位。无需 AXI 主机或 DDR 模型。

```bash
bash examples/node/timing.sh
```

检查脚本成功退出且最后一行为 `PASS timing CSR=55 RAM=11/22 response_stall=2`。日志首行给出列名，响应数据列显示低 64 位十六进制数。

下列 WaveDrom 图从同一次运行的采样记录生成。每列中间的上升沿对应日志中的 EDGE 编号，数据按十进制显示，斜线表示该信号在当前操作中不参与采样。图示只表达逐拍取值，不表示拍内传播延迟或固定环网延迟。上文的 E+0 对应这里的 EDGE 29。

### 寄存器写入和读回

![写入和读回字地址 5](waves/csr.svg)

EDGE 5 写入 55，EDGE 15 采样读回的 55。两次访问都指向 `bmi_addr_node=5`。中间的空拍属于两笔独立事务。寄存器不能用 `dev_ack` 延长读周期。[图源](waves/csr.json5)

### Memory 连续写

![首字等待三拍，随后连续写入两字](waves/wr.svg)

EDGE 29 至 31 保持字地址 0 和写数据 11，设备不得提前写入。EDGE 32 和 33 连续提交 11、22。两个字的 `mem_sel` 都为 1。[图源](waves/wr.json5)

### Memory 等待读

![等待两拍后读回两个字](waves/rd.svg)

EDGE 45 和 46 读请求已有效，读数据尚不可用。EDGE 47 和 48 分别采样 11、22。同步 RAM 可以在等待期间启动内部读，数据就绪后再拉高应答。应答沿若 `dev_rsp != 0`，本笔以设备错误结束，之前提交的字不会自动回滚。[图源](waves/rd.json5)

### 主动请求与响应反压

![命令被接收后，响应在反压期间保持](waves/response.svg)

以读寄存器为例，EDGE 12 接收命令，EDGE 15 在目标侧取数。EDGE 19 和 20 发起端尚未准备好，节点保持响应有效、状态和数据稳定。EDGE 21 交付数据 55，该沿不能同时接收下一笔命令。每个发起节点最多有一笔未完成的本地命令。[图源](waves/response.json5)

### 核对图与仿真

在项目根目录运行以下命令，用 Python 3.10 以上版本在临时目录生成 WaveDrom 图源，并与随包版本逐一比较。正常阅读和运行测试无需安装 WaveDrom。

```bash
set -e
root=$PWD
out=$(mktemp -d)
bash examples/node/timing.sh > "$out/trace"
(cd "$out" && python3 "$root/examples/node/waves.py" < trace)
for name in csr wr rd response; do
    cmp "$out/$name.json5" "docs/user/waves/$name.json5"
done
```

## 验证空洞和复位

1. 测试台单独读写 4098，还从 4097 开始写两个字。第二字落在空洞，目标整笔拒绝，`rsp_status=2`。测试台检查这几笔都没有拉高设备使能，再读回 4096、4097，值仍为 11、22。
2. 测试台向 4096 写 99，先让设备等待一个上升沿，再拉低全环的 `rst_n` 覆盖一个上升沿。复位取消未应答的写。测试台重新读取三个字，检查 55、11、22 都保留，并核对全程只有一次寄存器写和两次 RAM 写提交。

示例存储没有上电初值，测试台对每个有效地址都先写后读。换成自己的设备时，若需要上电即读，先定义初始化方式。全环同步复位须保留已提交的写入，并清除未完成的请求和旧应答。

本例未启用设备超时。测试台遇到任一节点的 `link_fault` 或仿真达到 300 拍会报错退出。设备超时、错误响应和隔离规则见[环网协议](../spec/ring49.md)。接入整桥时按[系统集成](integrate.md)连接业务节点，再按 [DMA 搬运](dma.md)配置传输。
