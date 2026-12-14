# RTL-05 位宽与符号

窄中间量已经丢失的高位无法通过后续扩展恢复。混合有符号数和无符号数还需核对比较语义。

[进位案例](cases/ring_bus/carry-width/README.md)用 4 位无符号加法对比运算前扩展与截断后扩展。它只覆盖进位边界，不能证明其他有符号运算正确。

可对照 [lowRISC 编码指南](https://github.com/lowRISC/style-guides/blob/854db0be5f7b0b97d2da7ba03d7e3b5ef541cda8/VerilogCodingStyle.md#L1626-L1769)。
