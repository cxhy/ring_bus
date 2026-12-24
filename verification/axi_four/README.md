# 四态检查

`axi_four.sv` 通过 AXI 寄存器启动两个通道，向无效输入驱动 X，并检查有效控制和数据。用例覆盖 8 字往返、读地址等待期间复位，以及写地址先被接收、写数据仍受反压时复位。激励在下降沿切换，在上升沿检查握手。

- `bash verification/axi_four/four_state.sh` 用 `PATH` 中的 `vcs` 编译原始 SystemVerilog，包含反压断言和各节点的可见信号检查。需要可工作的 VCS 环境。
- `bash verification/axi_four/iverilog.sh` 经 YoWASP Yosys 0.72 的 read_slang 将主机测试顶层及 RTL 转成 Verilog，用 Icarus Verilog 12 运行同一场景。工具从 PATH 取得。使用单独解包的 Debian amd64 工具时，将 `IVERILOG_ROOT` 指向含 bin、lib 的绝对路径。

Icarus 路径仅运行测试台的过程检查。它不支持这里的并发断言，未绑定节点内部监视器。转换后电路的四态行为仅作补充证据。原始 RTL 的 AXI 停顿保持另由 Verilator 和读写引擎有界检查覆盖。
