`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SDMQ 的刷新匹配: SDMQ 不记录 PA 最终是段式还是页式, 因此统一按 32GB 段匹配
//   - req_pa 取 PA[47:30] 的高 13 位 (PA[47:35]), 即 32GB 段号
//   - flush_sel_pa 是 PA[47:30], 低 5 位 (PA[34:30]) 不参与比较
module sdmq_flush_match
import sdecoder_pkg::*;
(
    input  logic [PA_WIDTH-1:0]         req_pa,
    input  logic [PA_BASE_WIDTH-1:0]    flush_sel_pa,
    output logic                        match
);

    wire [PA_HIGH_WIDTH-1:0] req_pa_high   = req_pa[PA_HIGH_LSB +: PA_HIGH_WIDTH];
    wire [PA_HIGH_WIDTH-1:0] flush_pa_high = flush_sel_pa[PA_UP_WIDTH +: PA_HIGH_WIDTH];

    assign match = (req_pa_high == flush_pa_high);

endmodule

`default_nettype wire
