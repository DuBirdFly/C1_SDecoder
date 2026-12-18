`ifndef _SDPWU_PKG_SVH_
`define _SDPWU_PKG_SVH_

package sdecoder_pkg;

    localparam SDPWU_NUM = 4;
    localparam PW_ID_WIDTH = $clog2(SDPWU_NUM);

    localparam PW_RDATA_WIDTH = 256;
    localparam PW_RDATA_ERR_WIDTH = 3;

endpackage

`endif // _SDPWU_PKG_SVH_
