`ifndef _SDECODER_CONSTANTS_SVH_
`define _SDECODER_CONSTANTS_SVH_

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN

    `define ASSERT_MSG_LABELED(label) `"[SDECODER] [ERROR] [ASSERT]: Assertion 'label' failed`"

    `define assert_clk(label,when) \
        label : assert property (@(posedge clk) disable iff (!rst_n || (rst_n === 1'bx)) when) else \
        $display(`ASSERT_MSG_LABELED(label));

    `define assert_x_value(label,data_valid,data) \
        label : assert property ( @(posedge clk) disable iff (!rst_n || (rst_n === 1'bx)) ((data_valid==1'b1) |-> (^data !== 1'bx)) ) else \
        $display(`ASSERT_MSG_LABELED(label));

`else
    // [INFO] 未开启 SDECODER_RTL_ASSERTIONS_ALL_EN 时, 把断言宏展开成无害的 localparam
    //        空实现, 使 RTL 里的 `assert_* 调用在关闭断言时仍能正常编译.
    //        label 参与 localparam 名, 同一作用域内重复 label 仍会在编译期报错;
    //        when 参数被忽略, 条件表达式不参与编译.
    //        这里不检查宏是否开启, 只负责兼容断言开/关两种编译.

    `define assert_clk(label,when) \
        localparam _unused_ok_assert_``label = 1'b0

    `define assert_x_value(label,data_valid,data) \
        localparam _unused_ok_assert_``label = 1'b0

`endif

`endif // _SDECODER_CONSTANTS_SVH_
