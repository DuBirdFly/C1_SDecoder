`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// PA 高 13 位 (PA[47:35]) 完全匹配, 即 32GB 段号相等
// pa 为全宽 PA, pa_base 为 PA[47:30] 形式
module sdecoder_pa_match_high_equal
import sdecoder_pkg::*;
(
    input  logic [PA_BASE_WIDTH-1:0]    pa_base,
    input  logic [PA_WIDTH-1:0]         pa,
    output logic                        match
);

    wire [PA_HIGH_WIDTH-1:0] base_high = pa_base[PA_UP_WIDTH +: PA_HIGH_WIDTH];
    wire [PA_HIGH_WIDTH-1:0] pa_high   = pa[PA_HIGH_LSB +: PA_HIGH_WIDTH];

    assign match = (pa_high == base_high);

endmodule

`default_nettype wire
