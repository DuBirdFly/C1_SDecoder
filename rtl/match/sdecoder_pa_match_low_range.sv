`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// PA 低 5 位 (PA[34:30]) 范围匹配: pa_base 低 5 位 <= pa 低 5 位 <= pa_up
// pa 为全宽 PA, pa_base 为 PA[47:30] 形式
module sdecoder_pa_match_low_range
import sdecoder_pkg::*;
(
    input  logic [PA_BASE_WIDTH-1:0]    pa_base,
    input  logic [PA_UP_WIDTH-1:0]      pa_up,
    input  logic [PA_WIDTH-1:0]         pa,
    output logic                        match
);

    wire [PA_UP_WIDTH-1:0] base_up = pa_base[PA_UP_WIDTH-1:0];
    wire [PA_UP_WIDTH-1:0] up      = pa[PA_BASE_LSB +: PA_UP_WIDTH];

    assign match = (up >= base_up) && (up <= pa_up);

endmodule

`default_nettype wire
