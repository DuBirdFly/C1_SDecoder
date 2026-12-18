
// ICG: Integrated Clock Gating
//
// ICG 常见用法:
//   - 作为时钟门控单元, 将连续不断的 CP 时钟转为仅在 E 信号有效时才传递的 Q 时钟
//   - 作为 Latch 的 Enable 信号, 将整拍信号 E 转为半拍低电平时钟下有效的信号 Q, 
//     从而实现 Latch 的连续写入功能
//   - 在 DFT 中使用 Lockup-Latch 解决 Hold Time Violation 问题
//
// ICG 的波形示意 (E 按整拍驱动, 上升/下降都踩在 CP 的上升沿上):
//   r_E 在低电平半拍采 E, 所以比 E 晚半个周期;
//   Q = CP & r_E, 只在高电平半拍有效, 也就是"E 有效的下一拍开窗".
//
// CP   __/‾‾\__/‾‾\__/‾‾\__/‾‾\__/‾‾\__/‾‾\__/‾‾\_______
// E    __/‾‾‾‾‾\___________/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾\__________
// r_E  _____/‾‾‾‾‾\___________/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾\_______
// Q    ________/‾‾\______________/‾‾\__/‾‾\__/‾‾\_______

`default_nettype none

module sdecoder_icg(
    input  logic CP     ,
    input  logic E      ,
    output logic Q
);

    `ifdef _CONFIG_FOR_FPGA_DESIGN_
        // FPGA 上没有标准 ICG 单元, 只能用 1 个负沿 DFF 加 1 个与门拼出来
        logic r_E;
        always_ff @(negedge CP) begin
            r_E <= E;
        end
        assign Q = CP & r_E;

    `else // _CONFIG_FOR_FPGA_DESIGN_
        // 最常见的 ICG 内部由 1 个 "低电平敏感的 DLatch" 和一个 "与门" 组成,
        // 通常不会由自己手写实现, 尽量例化标准单元中的 Latch Cell
        //
        // 为什么是 DLatch 而不是 DFF, 像 _CONFIG_FOR_FPGA_DESIGN_ 版本那样?
        //   - DFF 版本对时序要求更高
        //   - DFF 版本容易产生多余的时钟
        //   - DFF 比 DLatch 面积更大, Leakage 更高
        logic r_E;
        always_latch begin
            if (~CP) begin
                r_E <= E;
            end
        end
        assign Q = CP & r_E;

    `endif

endmodule

`default_nettype wire
