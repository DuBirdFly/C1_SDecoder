`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SDPWU_TOP: 例化 SDPWU_NUM 个 SDPWU
//   - SDMQ 的 Page Walk 请求轮转分发给空闲 (pw_start_valid) 的 SDPWU
//   - N 个 SDPWU 的 Page Walk 结果轮转仲裁后回给 SDMQ
//   - 访存读地址通道轮转仲裁后共用一套接口, 读数据通道按 pw_mem_rdata_id 路由

module sdpwu_top
import sdecoder_pkg::*;
import sdpwu_pkg::*;
#(
    parameter PWU_NUM = SDPWU_NUM
)(
    input  logic                                clk,
    input  logic                                rst_n,

    // 一级表基地址
    input  logic [PA_WIDTH-1:0]                 sdt_l1_base,

    // 访存接口 (读地址通道)
    output logic [PW_ID_WIDTH-1:0]              pw_mem_raddr_id,
    output logic [PA_WIDTH-1:0]                 pw_mem_raddr,
    output logic                                pw_mem_raddr_valid,
    input  logic                                pw_mem_raddr_ready,

    // 访存接口 (读数据通道)
    input  logic [PW_ID_WIDTH-1:0]              pw_mem_rdata_id,
    input  logic [PW_RDATA_WIDTH-1:0]           pw_mem_rdata,
    input  logic [PW_RDATA_ERR_WIDTH-1:0]       pw_mem_rdata_err,
    input  logic                                pw_mem_rdata_valid,
    output logic                                pw_mem_rdata_ready,

    // start 握手
    output logic                                pw_start_valid,
    input  logic                                pw_start_ready,
    input  SDPWU_START_t                        pw_start_item,

    // finish 握手
    input  logic                                pw_finish_ready,
    output logic                                pw_finish_valid,
    output SDPWU_FINISH_t                       pw_finish_item
);

    // SDPWU <-> SDPWU_TOP
    logic [PWU_NUM-1:0]             pw_start_valid_vector;
    logic [PWU_NUM-1:0]             pw_start_ready_vector;

    logic [PWU_NUM-1:0]             pw_finish_valid_vector;
    logic [PWU_NUM-1:0]             pw_finish_ready_vector;
    SDPWU_FINISH_t                  pw_finish_item_group [PWU_NUM];

    logic [PWU_NUM-1:0]             pw_mem_raddr_valid_vector;
    logic [PWU_NUM-1:0]             pw_mem_raddr_ready_vector;
    logic [PA_WIDTH-1:0]            pw_mem_raddr_group [PWU_NUM];
    logic [PW_ID_WIDTH-1:0]         pw_mem_raddr_id_group [PWU_NUM];

    logic [PWU_NUM-1:0]             pw_mem_rdata_valid_vector;
    logic [PWU_NUM-1:0]             pw_mem_rdata_ready_vector;

    // =====================================================================
    // SDPWU 例化
    // =====================================================================
    for (genvar genvar_i = 0; genvar_i < PWU_NUM; genvar_i++) begin : g_sdpwu
        sdpwu #(
            .PWU_ID (genvar_i)
        ) u_sdpwu (
            .clk                (clk                                 ),
            .rst_n              (rst_n                               ),
            .sdt_l1_base        (sdt_l1_base                         ),
            .pw_mem_raddr_id    (pw_mem_raddr_id_group[genvar_i]     ),
            .pw_mem_raddr       (pw_mem_raddr_group[genvar_i]        ),
            .pw_mem_raddr_valid (pw_mem_raddr_valid_vector[genvar_i] ),
            .pw_mem_raddr_ready (pw_mem_raddr_ready_vector[genvar_i] ),
            .pw_mem_rdata_id    (pw_mem_rdata_id                     ),
            .pw_mem_rdata       (pw_mem_rdata                        ),
            .pw_mem_rdata_err   (pw_mem_rdata_err                    ),
            .pw_mem_rdata_valid (pw_mem_rdata_valid_vector[genvar_i] ),
            .pw_mem_rdata_ready (pw_mem_rdata_ready_vector[genvar_i] ),
            .pw_start_valid     (pw_start_valid_vector[genvar_i]     ),
            .pw_start_ready     (pw_start_ready_vector[genvar_i]     ),
            .pw_start_item      (pw_start_item                       ),
            .pw_finish_ready    (pw_finish_ready_vector[genvar_i]    ),
            .pw_finish_valid    (pw_finish_valid_vector[genvar_i]    ),
            .pw_finish_item     (pw_finish_item_group[genvar_i]      )
        );
    end

    // =====================================================================
    // start: 有空闲 SDPWU 时向 SDMQ 申请请求, 握手当拍轮转分发给其中一个
    // =====================================================================
    assign pw_start_valid = |pw_start_valid_vector;

    sdecoder_rr_arb #(
        .N (PWU_NUM)
    ) u_start_arb (
        .clk                (clk                             ),
        .rst_n              (rst_n                           ),
        .en                 (pw_start_valid & pw_start_ready ),
        .req                (pw_start_valid_vector           ),
        .grant              (pw_start_ready_vector           )
    );

    // =====================================================================
    // finish: N 个 SDPWU 轮转仲裁, 等待握手期间保持当前选择和荷载不变
    // =====================================================================
    logic [PWU_NUM-1:0] pw_finish_grant;
    logic [PWU_NUM-1:0] pw_finish_lock_sel;
    logic               pw_finish_lock;
    logic [PWU_NUM-1:0] pw_finish_arb_req;

    assign pw_finish_arb_req = pw_finish_lock ? pw_finish_lock_sel : pw_finish_valid_vector;

    sdecoder_rr_arb #(
        .N (PWU_NUM)
    ) u_finish_arb (
        .clk                (clk               ),
        .rst_n              (rst_n             ),
        .en                 (1'b1              ),
        .req                (pw_finish_arb_req ),
        .grant              (pw_finish_grant   )
    );

    assign pw_finish_valid = |pw_finish_grant;

    always_comb begin
        pw_finish_item = '0;
        for (int i = 0; i < PWU_NUM; i++) begin
            if (pw_finish_grant[i]) begin
                pw_finish_item = pw_finish_item_group[i];
            end
        end
    end

    for (genvar genvar_i = 0; genvar_i < PWU_NUM; genvar_i++) begin : g_finish_ready
        assign pw_finish_ready_vector[genvar_i] = pw_finish_grant[genvar_i] & pw_finish_ready;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pw_finish_lock     <= 1'b0;
            pw_finish_lock_sel <= '0;
        end
        else if (pw_finish_lock) begin
            if (pw_finish_ready) begin
                pw_finish_lock     <= 1'b0;
                pw_finish_lock_sel <= '0;
            end
        end
        else if ((|pw_finish_grant) && !pw_finish_ready) begin
            pw_finish_lock     <= 1'b1;
            pw_finish_lock_sel <= pw_finish_grant;
        end
    end

    // =====================================================================
    // 访存读地址: N 个 SDPWU 轮转仲裁, 等待握手期间保持当前选择和地址不变
    // =====================================================================
    logic [PWU_NUM-1:0] pw_mem_raddr_grant;
    logic [PWU_NUM-1:0] pw_mem_raddr_lock_sel;
    logic               pw_mem_raddr_lock;
    logic [PWU_NUM-1:0] pw_mem_raddr_arb_req;

    assign pw_mem_raddr_arb_req = pw_mem_raddr_lock ? pw_mem_raddr_lock_sel : pw_mem_raddr_valid_vector;

    sdecoder_rr_arb #(
        .N (PWU_NUM)
    ) u_mem_raddr_arb (
        .clk                (clk                  ),
        .rst_n              (rst_n                ),
        .en                 (1'b1                 ),
        .req                (pw_mem_raddr_arb_req ),
        .grant              (pw_mem_raddr_grant   )
    );

    assign pw_mem_raddr_valid = |pw_mem_raddr_grant;

    always_comb begin
        pw_mem_raddr    = '0;
        pw_mem_raddr_id = '0;
        for (int i = 0; i < PWU_NUM; i++) begin
            if (pw_mem_raddr_grant[i]) begin
                pw_mem_raddr    = pw_mem_raddr_group[i];
                pw_mem_raddr_id = pw_mem_raddr_id_group[i];
            end
        end
    end

    for (genvar genvar_i = 0; genvar_i < PWU_NUM; genvar_i++) begin : g_mem_raddr_ready
        assign pw_mem_raddr_ready_vector[genvar_i] =
            pw_mem_raddr_grant[genvar_i] & pw_mem_raddr_ready;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pw_mem_raddr_lock     <= 1'b0;
            pw_mem_raddr_lock_sel <= '0;
        end
        else if (pw_mem_raddr_lock) begin
            if (pw_mem_raddr_ready) begin
                pw_mem_raddr_lock     <= 1'b0;
                pw_mem_raddr_lock_sel <= '0;
            end
        end
        else if ((|pw_mem_raddr_grant) && !pw_mem_raddr_ready) begin
            pw_mem_raddr_lock     <= 1'b1;
            pw_mem_raddr_lock_sel <= pw_mem_raddr_grant;
        end
    end

    // =====================================================================
    // 访存读数据: 按 pw_mem_rdata_id 路由回对应的 SDPWU
    // =====================================================================
    for (genvar genvar_i = 0; genvar_i < PWU_NUM; genvar_i++) begin : g_mem_rdata_valid
        assign pw_mem_rdata_valid_vector[genvar_i] = pw_mem_rdata_valid &
                                                     (pw_mem_rdata_id == PW_ID_WIDTH'(genvar_i));
    end

    always_comb begin
        pw_mem_rdata_ready = 1'b0;
        for (int i = 0; i < PWU_NUM; i++) begin
            if (pw_mem_rdata_id == PW_ID_WIDTH'(i)) begin
                pw_mem_rdata_ready = pw_mem_rdata_ready_vector[i];
            end
        end
    end

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN

    // =====================================================================
    // 仲裁与握手协议
    // =====================================================================
    `assert_clk(a_start_grant_onehot0, ($onehot0(pw_start_ready_vector)))
    `assert_clk(a_start_grant_from_valid, ((pw_start_ready_vector & ~pw_start_valid_vector) == '0))

    `assert_clk(a_finish_grant_onehot0, ($onehot0(pw_finish_grant)))
    `assert_clk(a_finish_grant_from_valid, ((pw_finish_grant & ~pw_finish_valid_vector) == '0))
    `assert_clk(a_pw_finish_valid_hold,
                ((pw_finish_valid & !pw_finish_ready) |=> pw_finish_valid))
    `assert_clk(a_pw_finish_item_stable,
                ((pw_finish_valid & !pw_finish_ready) |=> $stable(pw_finish_item)))

    `assert_clk(a_mem_raddr_grant_onehot0, ($onehot0(pw_mem_raddr_grant)))
    `assert_clk(a_mem_raddr_grant_from_valid,
                ((pw_mem_raddr_grant & ~pw_mem_raddr_valid_vector) == '0))
    `assert_clk(a_pw_mem_raddr_valid_hold,
                ((pw_mem_raddr_valid & !pw_mem_raddr_ready) |=> pw_mem_raddr_valid))
    `assert_clk(a_pw_mem_raddr_stable,
                ((pw_mem_raddr_valid & !pw_mem_raddr_ready) |=>
                 ($stable(pw_mem_raddr) && $stable(pw_mem_raddr_id))))

`endif

endmodule

`default_nettype wire
