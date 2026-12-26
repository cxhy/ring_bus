# 跑通第一次仿真

目标是看到 CPU 把 42 写进寄存器，再让 DMA 把它改成 99。需要 Linux、Bash、GNU coreutils、GNU Make、支持 C++17 的 G++ 和 Verilator。以下示例用 Verilator 5.052 和 GCC 14.2 测过。无需物理 DDR、UVM 或商业 VIP。

## 找到工作目录

- Git 检出使用含 `rtl/`、`verification/` 的仓库根目录。用 `git rev-parse HEAD` 记录版本。
- 若拿到独立 IP 包，在只含这一版归档与摘要的目录用 Bash 执行以下命令。把 `REVISION` 与提供方给出的完整提交号比对。另有 DV 包时也要[验配](verify.md)。

```bash
sha256sum --check --strict ring_bus-*.tar.gz.sha256 &&
tar -xzf ring_bus-*.tar.gz &&
cd ring_bus-*/ &&
cat REVISION &&
sha256sum --check --strict --quiet SHA256SUMS
```

任一检查失败都应停止。保留原包，重新取得同一版本的文件。摘要用于检查内容一致性，来源还需单独确认。

## 编译并运行

确认 `verilator --version` 能找到工具。在上述根目录执行，脚本会在临时目录编译和运行。一次复制整行。

<!-- check: start -->
```bash
TEST_CPP="$PWD/verification/axi4/example.cpp" ID_WIDTH=4 SEED=1 bash verification/axi4/run.sh
```

退出码为 0，最后一行应为

```text
PASS AXI4 example, register 42, burst 10/20, DMA IN 99
```

## 核对你看到的结果

[测试程序](../../verification/axi4/example.cpp)驱动[仿真顶层](../../verification/axi4/axi4_tb.sv)。这次用默认 8 GiB 窗口，`NODES=5`，实接编号 0、1、2、3。编号 4 空缺。下列 CPU 地址都是减去平台基址后的字节偏移。

| 顺序 | 操作 | 独立检查点 |
| --- | --- | --- |
| 1 | CPU 向节点 3 的字 1 写 42 | 从 `0x18000004` 读回 42 |
| 2 | 从 `0x18004000` 发两拍 INCR，写 10、20 | 节点内字 4096、4097，两拍 R 都是 OKAY，数据依次为 10、20 |
| 3 | DDR 模型的 `0x1000` 预置 99。IN 搬 4 字节到节点 3 的字 1 | 看到 DONE 后在目标模型直接查值为 99 |

## 没看到这行输出

| 现象 | 先检查 |
| --- | --- |
| 找不到脚本或源文件 | 当前目录、解包层级和[交付版本](limits.md)。不要从其他提交单独拷入文件 |
| 找不到编译器或头文件 | `command -v verilator g++ make`，核对 C++17 支持及临时目录空间。在同一终端重新运行 |
| 出现 `PASS axi4 ID_WIDTH=4 seed=…` | 这是另一套回归的输出。确认同一条命令传入了 `TEST_CPP` |
| 示例报告 FAIL 或超时 | 先在原样解压的包上复跑并保存第一条失败信息，再对照[诊断步骤](recovery.md)检查响应和数据 |

下一步看[地址和令牌](concepts.md)，或直接运行[自定义节点](node.md)。本例只验证默认配置和模型中的数据路径。
