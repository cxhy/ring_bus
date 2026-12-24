# 双 DMA 的可选 RAL 接入

模块验证可以直接把 `ring_ral` 连接到现有 CPU sequencer。SoC 已有寄存器树时，推荐用 `add_ring_submap` 挂一次子图，沿用 SoC 的前门和预测器。两者都使用 [ring_dma.ralf](../../../ral/ring_dma.ralf) 中的两个通道、每通道 18 个寄存器。外部节点字段、DDR 内容和节点 Memory 不在该模型内。只调用公共 DMA API 时不需要编译 RAL。

## 生成与编译

在已有工具环境中，从交付包根目录执行。也可以用 `bash verification/dv/run.sh ral` 完成生成、编译和仿真。

```bash
work=$(mktemp -d)
root=$PWD
(cd "$work" && ralgen -full64 -uvm -B -l sv -t ring_dma "$root/ral/ring_dma.ralf")
bash verification/dv/ral/prepare.sh "$work/ral_ring_dma.sv" "$work/ring_ral_model.svh"
```

`prepare.sh` 保留原文件，从派生 include 中移除工具生成的 `uvm_config_db` 全局 `RegisterModel_Debug` 发布。遇到其他发布形式或缺少预期顶层类时退出失败。不要再编译原生成文件，以免同名类型或 include guard 冲突。将以下参数并入上层编译命令，顺序为公共 API、RAL、上层 package 和 top。

```bash
-f verification/dv/api.f \
+incdir+"$work" +incdir+verification/dv/ral +incdir+verification/ral \
verification/dv/ral/ring_ral_pkg.sv
```

若已使用 `dv.f`，其中包含 `api.f`，只需添加 include 目录和 RAL package。后门还需要编译 [deposit.cpp](../../ral/deposit.cpp) 并开放相应层次的 VPI 读写权限，本地 VCS 示例使用 `-ntb_opts uvm-1.2 -debug_access+all`。仅用前门时可省去后门 include、绑定和 C++，此时不能执行包含后门步骤的 `smoke()`。

## 地址与连接

前门走 64 位系统**字节地址**、32 位小端整字传输。与 `ring_config.base` 一致，基址需 4 KiB 对齐，33 位窗口须完整落在 64 位地址空间内。若 CPU agent 接在 IP 本地侧，由边界适配器减一次基址，传给 IP 的地址为 33 位字节偏移。RAL 适配器不参与这次减法。

| 路径 | 设置 | DMA_IN.DDR_LO 的系统地址 |
| --- | --- | --- |
| 独立图 | `ral.build(B, 0)` 设置根图基址 | `B + 0x08000008` |
| 示例父图 | `ral.build(B, 1)` 设置父图基址为零，子图偏移为 B | `B + 0x08000008` |
| 现有父图 | 父图系统基址 P，`add_ring_submap(parent_map, B-P)` | `P + (B-P) + 0x08000008` |

`DMA_OUT.DDR_LO` 的偏移是 `0x10000008`。每个实例使用不同模型名、基址和绑定句柄。不要同时设置子图的绝对基址和父图偏移。示例适配器支持每拍 32 位、按字节寻址的 map。更宽的系统总线需由上层定义宽度转换和字节通道映射。

### 独立图或示例父图

在可见 DUT 的 HDL 作用域内定义相对实例和 VPI 全路径。下面的 `u_ip` 和 `chip_tb` 替换为实际层次，二者须指向同一 `axi4_ring_dma`。后门 include 自动撤销这两个宏。

```systemverilog
import uvm_pkg::*;
import ring_ral_pkg::*;
`define RING_DMA_DUT u_ip
`define RING_DMA_PATH "chip_tb.u_ip"
`include "ring_backdoor.svh"

ring_ral ral;
initial begin
    ral = new("dma0");
    ral.build(cpu_base, $test$plusargs("SUBMAP"));
    dma_connect_backdoor(ral.model);
    // host_path 是上层为此实例选择的精确 UVM 组件路径。
    uvm_config_db#(ring_ral)::set(null, host_path, "ral", ral);
    run_test();
end
```

将上述初始化合入原有的 `run_test()` 之前，可参考 [soc_top.sv](../example/soc_top.sv) 和 [soc_pkg.sv](../example/soc_pkg.sv) 中的 `DV_RAL` 分支。上层组件在 build 阶段用 `uvm_config_db#(ring_ral)::get(this, "", "ral", ral)` 取回句柄，并在返回失败时终止。connect 阶段调用 `ral.connect(cpu_seqr, signals)`。现有 `uvm_sequencer #(ring_bus_item)` 和 driver 继续拥有总线，RAL 不创建第二套驱动。driver 在 `item_done()` 前回填原请求的 `data` 和 `status`，不单发响应。

### 接入已有 SoC 寄存器树

```systemverilog
ral_sys_ring_dma dma0;
// 在 SoC 所有子图建好、根锁定前执行，P 为 cpu_map 的系统基址。
dma0 = add_ring_submap(cpu_map, B - P, "dma0");
// 上层按原有流程统一完成锁定、复位、sequencer 和预测器配置。
soc_model.lock_model();
soc_model.reset();
```

子图可直接用 `dma0.DMA_IN.DDR_LO.read(st, data, UVM_FRONTDOOR)` 等标准 API。由上层把同一 `dma0` 句柄送到 HDL 绑定作用域，锁定并确定最终地址后调用一次 `dma_connect_backdoor(dma0)`。该函数对每个寄存器扣除模型系统基址，再绑定本地偏移。此路径无需另外构造 `ring_ral`。若 SoC 使用原生 VIP transaction，保留上层已有的 adapter。

## 预测、互斥和错误

- `ral.connect(cpu_seqr, signals)` 默认启用根图自动预测，只看经过该 RAL 的事务。CPU API 直访、其他主机和硬件自主更新都可能让镜像过期。状态、进度和 IRQ 应通过实际读取确认。
- 若已有 monitor 驱动的预测器，调用 `ral.connect(cpu_seqr, signals, 0)` 或由 SoC 根图关闭自动预测。把成功完成的事务按系统地址送入唯一的预测器，错误和复位取消的事务不参与预测。被动环境只监听和预测，禁止前门激励及后门写。不要用 `smoke()` 验收被动路径。
- `read/write` 阻塞到 driver 完成，适配器无独立超时。宿主负责处理停滞和复位，在取消时返回 `RB_RESET` 并结束原请求。所有非 `RB_OK` 映射为 `UVM_NOT_OK`，查看驱动记录区分原因。成功事务若 `req.data` 含未知位，适配器返回 `UVM_HAS_X`。任何非 `UVM_IS_OK` 的数据均不可采信。
- 每个通道的配置、启动和完成清理由同一持有者串行执行。CPU sequencer 只仲裁逐笔事务，不能保证多寄存器原子性。上层须协调公共 API、直接 RAL 调用和后门，禁止在同一通道并发改写。
- 复位期间停止发新请求，结束或取消在途请求后由模型所有者调用 `root.reset()`，在恢复访问前确认硬件复位已释放。模型复位不驱动 DUT。UVM 1.2 即使操作失败也可能改变镜像。故障后应从有效的前门读或后门 `peek` 恢复镜像。

## 后门边界和对照测试

[后门](../../ral/dma_backdoor.svh)读取实际 RTL 字段。写仅允许复位释放、目标通道空闲时在时钟下降沿更新可写配置。请在上升沿采样及其非阻塞赋值完成后访问。CTRL 启动、IRQ_STATUS 写一清零和所有只读寄存器的 `poke` 均返回 `UVM_NOT_OK`。启动、清中断等副作用通过前门整字写入。后门写不会形成总线事务，依赖总线记录的检查器不会自动观察到它。UVM 1.2 的 `uvm_reg_data_t` 是二态类型，需检查 X/Z 时使用 HDL 作用域的 `dma_peek(offset, logic_data, ok)` 配合 `$isunknown`。

在首次复位释放后的下降沿、两个通道仍处于复位初值时调用 `ral.smoke()`。示例 driver 要在下降沿返回，确保随后的后门写落在稳定时段。保持同一接线和非零 B，分别不带及带 `+SUBMAP` 运行。每种模式只改变模型挂接方式。比对两次运行的 CPU 日志，均应按 IN、OUT 顺序在各自 DDR_LO 上完成写、读、写三笔前门访问，并打印 `[RING_RAL] PASS submap=0` 或 `submap=1`。同时检查 UVM 错误计数和原有断言。

测试逐通道核对前门写和镜像、后门读、后门写和前门读回，最后前门清零 DDR_LO。对 CTRL、IRQ_STATUS、STATUS 的拒绝写逐项检查返回值，随后重新 peek 以核实硬件和镜像。该测试不启动 DMA。项目全仓另外提供完整寄存器映射、实际 W1C 效果和忙时写保护回归，命令为 `bash verification/ral/vcs.sh`。

`signals` 与 [公共 API](../API.md) 共用同一 `ring_state`。driver 必须检查 `req.canceled()`。示例 `+PREDICTOR` 将已成功完成且数据确定的 CPU 请求经 `driver.completed` 接入 `uvm_reg_predictor`，使用 `ring_reg_adapter convert = new(signals)`，关闭自动预测后调用 `ral.smoke(predictor)`。它额外检查 API 直写和全环复位后的镜像。如果还有别的发起者，改用能看到全部完成事务的总线 monitor，并只保留一个预测来源。
