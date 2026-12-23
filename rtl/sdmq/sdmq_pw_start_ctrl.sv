`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdmq_pw_start_ctrl
import sdecoder_pkg::*;
(
    input  logic                    clk,
    input  logic                    rst_n,

    input  SDMQ_ITEM_t              items               [SDMQ_DEPTH],
    input  logic [SDMQ_DEPTH-1:0]   items_age_matrix    [SDMQ_DEPTH],

    input  logic [SDMQ_DEPTH-1:0]   pw_start_ready_vector,
    output logic [SDMQ_DEPTH-1:0]   pw_start_valid_vector,

    input  logic                    pw_start_valid,
    output logic                    pw_start_ready,
    output SDPWU_START_t            pw_start_item
);

    logic [SDMQ_DEPTH-1:0] pw_start_oldest_vector;
    SDMQ_ITEM_t            pw_start_oldest_item;

    wire pw_start_en = pw_start_valid & pw_start_ready;

    assign pw_start_ready = |pw_start_oldest_vector;
    assign pw_start_valid_vector = pw_start_en ? pw_start_oldest_vector : '0;

    assign pw_start_item.pa                = pw_start_en ? pw_start_oldest_item.req_item.pa : '0;
    assign pw_start_item.sdmq_start_vector = pw_start_valid_vector;

    sdecoder_age_matrix_find_oldest #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_find_oldest_pw (
        .matrix     (items_age_matrix       ),
        .item_valid (pw_start_ready_vector  ),
        .oldest_vec (pw_start_oldest_vector )
    );

    sdecoder_mux_onehot0 #(
        .N     (SDMQ_DEPTH     ),
        .WIDTH ($bits(SDMQ_ITEM_t))
    ) u_onehot0_mux (
        .sel  (pw_start_oldest_vector),
        .din  (items),
        .dout (pw_start_oldest_item)
    );

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // pw_start_valid 由 SDPWU_CTRL 发起: valid 拉高后到握手前不能撤销
    // 荷载 pw_start_item 由 SDMQ 在 ready 侧给出, 设计方案允许 ready 及其荷载中途变化,
    // 因此这里不写标准的 data 保持断言
    `assert_clk(a_pw_start_valid_hold, ((pw_start_valid & !pw_start_ready) |=> pw_start_valid))

    // 选出来的最老条目必须严格 onehot0
    `assert_clk(a_pw_start_oldest_onehot, $onehot0(pw_start_oldest_vector))
`endif

endmodule

`default_nettype wire
