# 8 MiB 窗口如何访问 4 MiB 节点

CPU 只留出 8 MiB，节点 7 却要放下 4 MiB 的数据。桥会为它保留一个 128 KiB 的地址槽。槽的前半固定，后半可以切换。下例按硬件实例参数生成软件和 DV 使用的地址表，再分别检查计算结果和真实页切换。

先确认[编译清单](../../rtl/axi4/axi4_ring_dma.f)含 `rtl/axi4/capacity.sv`，桥声明了 `WINDOW_BYTES` 和 `DEVICES`。若缺少这些入口，先按[升级检查](limits.md)确定版本。

## 决定窗口和设备容量

先定拓扑 `NODES` 和 AXI ID 宽度 `ID_WIDTH`。再指定 CPU 窗口总字节数 S 和每个实际业务节点的总容量 C。下面是 [board.sv](../../integration/capacity/board.sv) 中的参数，实例只做展开，端口留空。还要接节点、实现存储、权限和复位。

```systemverilog
import capacity::*;
axi4_ring_dma #(
    .NODES(8), .ID_WIDTH(4),
    .WINDOW_BYTES(size(8, MiB)),
    .DEVICES({dev(4, 128, KiB), dev(7, 4, MiB)})
) u_ring ();
```

S 为 1 MiB 至 8 GiB 的 2 次幂，C 为 16 KiB 至 128 MiB 的 2 次幂，含开头 16 KiB 寄存器。1 MiB 窗口仅支持 16 KiB 节点。按 ID 严格递增列出 3 到 NODES−1 之间的业务节点。容量之和可超过窗口。省略设备表仅支持默认 8 GiB，沿用默认驱动，不运行实例导出。

容量控制地址转换和边界检查。ID 0 至 2 由桥占用，不填入 `DEVICES`。要扩大 RAM，还需要调整设备实现和读写权限。每个实例都要按[系统集成](integrate.md)核对完整窗口命中、地址位宽和回环接线。

**不要用 `DEVICES` 代替 DMA 访问控制。** 显式配置时，CPU 访问表外业务槽会在桥内收到 SLVERR，导出驱动也会拒绝表外目标。如果绕过驱动直接编程，编号合法但未列出的 ID 在 DMA 硬件中仍沿用协议地址上限。IN 可能先从 M0 读数据，再因环上没有该节点而报 `ERR_CODE=6`。系统必须约束提交者、目标权限和 DDR 可达范围。

## 导出并核对

在 IP 根目录运行。需要 uv、Python 3.11+、pyslang 12.3.0 及 C11 编译器。离线前准备依赖或取得同一实例的配套导出文件。`check` 要求文件集完全一致，编译产物放在导出目录外。

<!-- check: export -->
```bash
set -e
cap=integration/capacity
tmp=$(mktemp -d)
uv run --no-project "$cap/export.py" build board.u_ring "$tmp/board" --source "$cap/board.sv" --platform "$cap/platform.json"
uv run --no-project "$cap/export.py" check board.u_ring "$tmp/board" --source "$cap/board.sv" --platform "$cap/platform.json"
cat "$tmp/board/map.csv"
gcc -std=c11 -Wall -Wextra -Werror -I"$tmp/board" examples/capacity/address.c "$tmp/board/ring_dma_driver.c" -o "$tmp/check"
"$tmp/check"
```

核对 `AXI=23` 和下列末行。[C11 示例](../../examples/capacity/address.c)还检查直映槽末字、第 1 页起点、第 63 页末字、未对齐、缺号、越界和 DMA 末字长度。

```text
PASS page=33 offset=0xf0004 word=0x84001
```

换板时按编译顺序逐个传入上层 `--source`，改完整实例路径和 `--platform`。核对宏、覆盖参数、DDR 路由和 `manifest.json`。工具不能恢复上游截断或猜出外部宏。省略平台清单只验证相对布局。

导出的 `ring_dma.h`、`rb_capacity.h` 和两份 driver 文件一起编译。按[验证指南](verify.md)用这一组 `ring_dma.ralf` 生成实例模型并更新前门地址，DV 用 `dv.json` 和 `rb_capacity.svh`。混用默认头文件会访问错误的槽。新配置换空目录重新导出。

## 从物理字节偏移 x 算 MMIO

先检查 4 字节对齐和访问范围。以下全为窗口内相对字节地址，末字节包含在内。`T=S/64=0x20000`，`B=ID×T`，`H=T/2=0x10000`。

| 区域 | CPU 范围或起点 | 节点物理字节 |
|---|---|---|
| PAGE_7 | 0x1c | 选择 1 至 63，复位 1 |
| DMA IN、OUT | 0x20000、0x40000 | [通道相对偏移](registers.md) |
| 节点 4，C ≤ T | 0x80000 至 0x9ffff | 0 至 0x1ffff，直接 B+x |
| 节点 7，固定半槽 | 0xe0000 至 0xeffff | 0 至 0xffff，直接 B+x |
| 节点 7，动态半槽 | 0xf0000 至 0xfffff | p×H 至 (p+1)×H−1 |

对分页节点，若 x ≥ H，选 `p=floor(x/H)`，再用 `B+H+(x mod H)`。取 x=0x210004，页号为 33，页内偏移为 4。CPU 访问 0xf0004，DMA 使用物理字地址 0x84001。再取最后一个字 x=0x3ffffc，选 63，访问 0xffffc。DMA 不切页，始终传节点 7 和物理字地址 `x/4=0xfffff`。相同 CPU 地址在第 1 页实际对应 0x1fffc。两次访问都可能成功，数据却来自不同位置。

1. 调用 `rb_locate(id,x,&loc)`，失败就停止。`loc.page==0` 表示固定区，直接访问，不向选择器写 0。
2. 动态访问先取得该节点所有 CPU 使用者共用的锁。向平台基址加 `loc.selector_offset` 整字写 `loc.page`。等 B 成功后才发依赖访问。非法页和部分选通写会报错并保留原值。全零选通跳过。
3. 访问基址加 `loc.offset`。跨页搬运要分段，不能把动态半槽末尾当作连续地址。最后一次响应完成后释放锁。若超时，保持隔离，按[恢复步骤](recovery.md)排除在途请求。

AR、AW 各在握手上升沿锁存地址，W 先到不选页。页号在执行写的沿后生效。同沿读选择器或握手数据地址仍取旧页。复位恢复第 1 页，已提交写不回滚。上述 C 程序验证换算。实际桥的页切换由[分页回归](../../verification/capacity/regression.cpp)验证。它使用另一套配置，接的是节点 3。在 IP 根目录执行

<!-- check: page -->
```bash
SEED=301 bash verification/capacity/run.sh PAGED
```

应看到 `PASS capacity PAGED seed=301`。回归直接核对两次返回的数据。下表是这次仿真额外采样的信号，终端只打印汇总。具体周期数随等待而变。

## 同址读到两个数

PAGED seed 301 的上升沿记录如下。这里的地址是节点 3，选择器在 0xc，动态半槽从 0x70000 开始。样本从首次复位沿 0 编号，计入每个复位沿。表中只列握手，数据为十进制。

| 沿 | 实际握手 | 结果 |
|---|---|---|
| 640 | AW 0xc 与 W 2 | 收到改页写 |
| 641 | AR 0x70000 | 写执行同沿，地址取旧页 1 |
| 642 | B | 写响应被接收 |
| 657 | R | OKAY，读到 10 |
| 658 | AR 0x70000 | 使用页 2 |
| 676 | R | OKAY，读到 20 |

故意提前发 AR 才能复现第一次读。普通软件应等 B 成功。两次 OKAY 只说明总线访问成功。

换用自己的板级实例时，按[导出指南](../../integration/capacity/README.md)重新生成文件，再[接入驱动](software.md)。
