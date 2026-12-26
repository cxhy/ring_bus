# 按桥实例导出地址表和驱动

在 SoC 顶层给 `axi4_ring_dma` 指定 `WINDOW_BYTES` 和按物理 ID 递增的 `DEVICES`。导出工具按实例路径读取展开后的参数。默认 `DEVICES=1'b0` 没有业务节点容量表，工具会拒绝导出。这种配置沿用 [sw](../../sw/driver.md) 和 [RALF](../../ral/ring_dma.ralf)。

## 生成并核对示例

在仓库或 IP 包根目录运行。需要 Python 3.11+ 和 pyslang 12.3.0。以下命令用 uv 读取脚本内的依赖版本。测试还需要 GCC。

```sh
out=$(mktemp -d)
cap=integration/capacity
uv run --no-project "$cap/export.py" build board.u_ring "$out/board" \
    --source "$cap/board.sv" --platform "$cap/platform.json"
uv run --no-project "$cap/export.py" check board.u_ring "$out/board" \
    --source "$cap/board.sv" --platform "$cap/platform.json"
uv run --no-project "$cap/test_export.py"
```

[board.sv](board.sv) 仅演示实例参数，端口留空。该实例的 CPU 窗口为 8 MiB，地址宽度为 23 位。每个槽占 128 KiB。节点 4 从 `0x80000` 起直映 128 KiB。节点 7 的 4 MiB 分成 64 页。第 0 页固定在 `0xe0000`，其余页通过偏移 `0x1c` 的寄存器选入 `0xf0000` 起的 64 KiB 窗口。所有偏移都以 CPU 窗口起点为基准，单位为字节。

## 换用 SoC 实例

1. 把 `board.u_ring` 换成目标桥的完整实例路径。工具自动读取 [RTL 清单](../../rtl/axi4/axi4_ring_dma.f)。每个上层 SV 文件按编译顺序传一次 `--source`。各文件独立预处理。上层模块需声明时间单位和精度，可沿用示例的 `` `timescale 1ns/1ps ``。工具无法自动取得外部编译命令中的宏、参数覆盖和库配置。上层表达式中已发生的显式截断也无法恢复。
2. 可选的 `--platform` 接收[平台清单](platform.json)。工具复用 [check.py](../check.py) 检查基址、DDR 范围、超时参数和等待关系，并将 `cpu_addr_bits`、`NODES`、`ID_WIDTH` 和设备 ID 与该实例逐项比对。省略该选项时，导出结果只描述相对地址。
3. 为每个实例选择单独的新目录。用 `build` 生成文件后，保留相同输入，改用 `check` 重新展开并逐字节核对。缺少、改动或多出的文件都会使检查失败。重新配置后换新目录构建。

| 输出 | 使用方法 |
| --- | --- |
| `ring_dma.h`、`rb_capacity.h`、`ring_dma_driver.c`、`ring_dma_driver.h` | 在同一目录使用这一组 C11 文件。编译导出目录下的驱动。该驱动按实例的槽宽访问 DMA，提交直接任务和描述符前检查每项的节点容量 |
| `ring_dma.ralf` | 使用实例的 DMA 基址生成寄存器模型。仅分页节点有 `PAGE_<ID>`，复位页为 1。业务节点内部寄存器由集成方描述 |
| `rb_capacity.svh` | 在导入 `ring_dv_pkg::*` 的作用域包含此文件。用 `apply_ring_capacity(cfg)` 配置 DV 的编号上界、CPU 窗口及设备容量。另设允许访问的 `cfg.targets`，示例两个设备全开时为 `64'h90` |
| `dv.json`、`map.csv` | 查阅各业务节点的物理容量、固定区和动态窗口。表中末地址含该字节。`pages` 包含固定页。`dv.json` 还给出地址位宽和 DMA 偏移 |
| `manifest.json` | 核对输入摘要、实例路径、平台检查范围、工具版本及输出摘要 |

CPU 访问前用 `rb_locate(id, offset, &loc)` 把节点内字节偏移换算成相对 MMIO 地址。返回失败时停止访问。若 `loc.page` 非零，先取得该节点的锁，把页号写到 `loc.selector_offset`，等写响应成功后再访问 `loc.offset`。等此次访问完成后释放锁。若 `loc.page` 为零，直接访问固定区，不写页号。

DMA 用 `rb_capacity_prepare` 检查物理字地址和字节长度。即使 CPU 已换页，DMA 仍使用同一个物理字地址。容量检查不能判断节点内部是否有地址空洞。多实例导出的 C 标识符和 RAL 类型同名，分别编译时需隔离命名空间。
