`ifndef _SDECODER_CONSTANTS_SVH_
`define _SDECODER_CONSTANTS_SVH_

`ifdef ASSERT_ON

    `define ASSERT_MSG_LABELED(label) `"[SDECODER] [ERROR] [ASSERT]: Assertion 'label' failed`"

    `define assert_clk(label,when) \
        label : assert property (@(posedge clk) disable iff (!rst_n || (rst_n === 1'bx)) when) else \
        $display(`ASSERT_MSG_LABELED(label));

    `define assert_x_value(label,data_valid,data) \
        label : assert property ( @(posedge clk) disable iff (!rst_n || (rst_n === 1'bx)) ((data_valid==1'b1) |-> (^data !== 1'bx)) ) else \
        $display(`ASSERT_MSG_LABELED(label));

`endif

`endif // _SDECODER_CONSTANTS_SVH_
