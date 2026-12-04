`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module pa_in_range_match
import sdecoder_pkg::*;
(
    input  logic [PA_BASE_WIDTH-1:0]    pa_base,
    input  logic [PA_UP_WIDTH-1:0]      pa_up,

    input  logic [PA_BASE_WIDTH-1:0]    pa,
    output logic                        match
);

    wire [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] high      = pa[PA_BASE_WIDTH-1:PA_UP_WIDTH];
    wire [PA_UP_WIDTH-1:0]               up        = pa[PA_UP_WIDTH-1:0];
    wire [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] base_high = pa_base[PA_BASE_WIDTH-1:PA_UP_WIDTH];
    wire [PA_UP_WIDTH-1:0]               base_up   = pa_base[PA_UP_WIDTH-1:0];

    wire high_match  = (high == base_high);
    wire range_match = (up >= base_up) && (up <= pa_up);

    assign match = high_match && range_match;

endmodule

`default_nettype wire
