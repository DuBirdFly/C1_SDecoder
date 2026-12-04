`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdmq_pw_start_ctrl
import sdecoder_pkg::*;
(
    input  logic                    clk,
    input  logic                    rst_n,

    input  logic [SDMQ_DEPTH-1:0]   matrix [SDMQ_DEPTH],

    input  SDMQ_ITEM_t              pw_items [SDMQ_DEPTH],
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

    assign pw_start_item.pa                = pw_start_en ? pw_start_oldest_item.req_pa : '0;
    assign pw_start_item.sdmq_start_vector = pw_start_valid_vector;


    age_matrix_find_oldest #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_find_oldest_pw (
        .matrix     (matrix                ),
        .item_valid (pw_start_ready_vector ),
        .oldest_vec (pw_start_oldest_vector)
    );

    sdmq_items_mux u_sel_mux (
        .sel   (pw_start_oldest_vector),
        .items (pw_items              ),
        .item  (pw_start_oldest_item  )
    );

`ifdef ASSERT_ON
    `assert_clk(a_pw_start_oldest_onehot, $onehot0(pw_start_oldest_vector))
`endif

endmodule

`default_nettype wire
