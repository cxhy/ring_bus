# DMA 寄存器模型与验证后门

[ring_dma.ralf](ring_dma.ralf) 的顶层为 `ring_dma`。一个 `dma_channel` 块复用两次，`DMA_IN` 和 `DMA_OUT` 各有 18 个 32 位寄存器。地址相对 [AXI4 Slave](../docs/spec/axi4-bridge.md) 窗口，单位为字节。模型只描述桥内实现的两组寄存器。外部设备的寄存器与 Memory 由各自的节点定义。

上面的文件与下方后门路径适用于默认 33 位映射。显式指定 `DEVICES` 时用[实例导出的 RALF](../integration/capacity/README.md) 生成前门模型。选页寄存器仅在分页节点存在。页号 0 无效，随机写测试须按合法范围约束。默认后门没有选页路径。

## 重新生成

在项目根运行。生成器从 [RTL](../rtl/axi_dma/axi_ring_channel.sv) 读取偏移，核对 [C 接口](../sw/ring_dma.h) 的命名和偏移。[生成器](../tools/gen_dma_ralf.py)中的 `FIELDS` 维护位宽、权限、存储路径和逻辑读值。变更字段时同步修改该表。两份输出一起生成、一起核对。

```bash
uv run --no-project --python 3.12 python tools/gen_dma_ralf.py
uv run --no-project --python 3.12 python tools/gen_dma_ralf.py --check
out=$(mktemp -d)
bash verification/ral/ralgen.sh "$out"
```

先配置工具环境，或用 `RING_VCS_ENV` 指定从调用目录解析的环境脚本。最后一条命令从 `PATH` 调用 Synopsys 的 `ralgen`，使用 `-full64 -uvm -B -l sv -t ring_dma` 生成 `$out/ral_ring_dma.sv`。模型类为 `ral_sys_ring_dma`。总线基址只应在系统映射时加一次。CTRL 建模为 WO，硬件读回零。STATUS、进度、索引、错误信息和 IRQ_STATUS 是易变字段。IRQ_STATUS.PENDING 为 W1C。

## 后门调用

[可执行测试台](../verification/ral/ral_tb.sv)展示完整接法。编译 [deposit.cpp](../verification/ral/deposit.cpp)，为仿真器打开寄存器读写可见性，添加 `verification/ral` 到 include 搜索路径。在测试台模块内指定实例路径。

```systemverilog
`define RING_DMA_DUT dut
`define RING_DMA_PATH "ral_tb.dut"
`include "dma_backdoor.svh"
`undef RING_DMA_DUT
`undef RING_DMA_PATH
```

`RING_DMA_DUT` 是测试台可见的实例，`RING_DMA_PATH` 是同一个实例的完整 VPI 路径。调用方在复位释放、总线配置静止后，在下降沿准备数据，避开上升沿的 RTL 更新。地址使用窗口内的 33 位字节偏移。

```systemverilog
bit ok;
logic [31:0] data;
@(negedge clk);
dma_poke(33'h0800_0008, 32'h0010_0000, ok);
if (!ok) $fatal(1, "DMA IN DDR_LO deposit failed");
dma_peek(33'h0800_0008, data, ok);
if (!ok || data !== 32'h0010_0000) $fatal(1, "DMA IN DDR_LO mismatch");
```

`dma_peek` 返回当前逻辑读值，包括未出错时为零的故障地址。它不会推进时钟或触发设备访问。`dma_poke` 只接受空闲通道的普通 RW 存储和已知数据，保留 64 位地址的另一半。复位、忙时、非法偏移、只读字段、CTRL 和 IRQ_STATUS 写入返回失败。启动、W1C 和总线权限检查应通过正常 AXI 访问。禁止与其他配置者争用。后门只用于仿真。

## 在 UVM 中调用

编译 UVM 1.2，先包含 `uvm_macros.svh` 和生成的 `ral_ring_dma.sv`。在上述任务所在模块内导入 `uvm_pkg::*` 并包含 [dma_uvm.svh](../verification/ral/dma_uvm.svh)。模型完成构建和地址映射后连接后门。

```systemverilog
ral_sys_ring_dma model;
uvm_status_e status;
uvm_reg_data_t data;
initial begin
    model = new("bridge");
    model.build();
    model.lock_model();
    model.reset();
    dma_connect_backdoor(model);
    wait (rst_n === 1'b1);
    @(negedge clk);
    model.DMA_IN.DDR_LO.poke(status, 'h1000);
    if (status != UVM_IS_OK) $fatal(1, "poke failed");
    model.DMA_IN.DDR_LO.peek(status, data);
    if (status != UVM_IS_OK || data != 'h1000) $fatal(1, "peek failed");
end
```

该类接入 UVM 的 `peek/poke`。使用 UVM 常规前门 `read/write` 时需接项目自己的 sequencer 和 adapter。仓库另提供可直接发 AXI4 事务的 [C++ 后端](../verification/axi4/README.md)。

## 验证

- `bash verification/ral/run.sh` 用 Tcl 8.6 展开本项目所用的 RALF 语句，Verilator 5.052 经 AXI4 逐地址核对复位、掩码、权限、前后门读写和中断。Tcl 检查器仅用于本项目子集。
- `bash verification/ral/vcs.sh` 重新生成 UVM 模型，在 VCS 中检查生成模型的地址、位宽、复位、权限、易变属性和后门读写，再执行 AXI4 读回。用 `RALGEN_TIMEOUT` 设置厂商生成器的超时秒数，默认 600。
