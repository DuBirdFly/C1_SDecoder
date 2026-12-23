`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SLA 计算
//   SLA[52:30] = S_PFN[52:30] + (PA[34:30] - PA_Base[34:30])
//   SLA[29:0]  = PA[29:0]

module sla_calc
import sdecoder_pkg::*;
(
    input  logic [S_PFN_WIDTH-1:0]              s_pfn,
    input  logic [PA_WIDTH-1:0]                 pa,
    input  logic [PA_BASE_WIDTH-1:0]            pa_base,
    output logic [SLA_WIDTH-1:0]                sla
);

    wire [S_PFN_WIDTH-1:0] sla_base;

    assign sla_base = s_pfn +
                      pa[PA_BASE_LSB +: PA_UP_WIDTH] -
                      pa_base[PA_UP_WIDTH-1:0];
    assign sla      = {sla_base, pa[PA_BASE_LSB-1:0]};

endmodule

`default_nettype wire
