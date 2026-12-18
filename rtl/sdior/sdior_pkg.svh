`ifndef _SDIOR_PKG_SVH_
`define _SDIOR_PKG_SVH_

package sdior_pkg;

    // =======================================================
    localparam SDIOR_ADDR_WIDTH     = 4;
    localparam SDIOR_DATA_WIDTH     = 64;

    localparam SDIOR_IS_PA_LSB      = 0;
    localparam SDIOR_PTBR_LSB       = 4;

    localparam ADDR_SDECODER_IA     = 0;
    localparam ADDR_SDECODER_IS     = 1;
    localparam ADDR_SDECODER_PTBR   = 2;

endpackage

`endif // _SDIOR_PKG_SVH_
