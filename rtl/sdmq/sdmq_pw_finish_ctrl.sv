`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdmq_pw_finish_ctrl
import sdecoder_pkg::*;
(
    input  logic                    clk,
    input  logic                    rst_n,

    // Page Walk 结束
    input  logic                    pw_finish_valid,
    output logic                    pw_finish_ready,
    input  SDPWU_FINISH_t           pw_finish_item,

    // SDMQ 条目的内容
    input  SDMQ_ITEM_t              items               [SDMQ_DEPTH],

    // 标记 SDMQ 条目
    output SDPWU_FINISH_t           pw_finish_mark_item,
    output logic                    pw_finish_mark_en,

    // 装填 SDTLB
    output logic                    fill_sdtlb_valid,
    input  logic                    fill_sdtlb_ready,
    output SDTLB_TAG_ITEM_t         fill_sdtlb_tag_item,
    output SDTLB_DATA_ITEM_t        fill_sdtlb_data_item
);

    typedef enum logic [1:0] {
        S_IDLE,
        S_FILL
    } STATE_e;

    STATE_e         state;

    SDMQ_ITEM_t     pw_finish_self_item;
    logic           fill_sdtlb_need;

    wire pw_finish_en  = pw_finish_valid & pw_finish_ready;
    wire fill_sdtlb_en = fill_sdtlb_valid & fill_sdtlb_ready;

    // =====================================================================
    // 获取发起 Page Walk 的 SDMQ 条目的内容
    // =====================================================================
    sdecoder_mux_onehot0 #(
        .N     (SDMQ_DEPTH     ),
        .WIDTH ($bits(SDMQ_ITEM_t))
    ) u_onehot0_mux (
        .sel  (pw_finish_item.sdpwu_start_item.sdmq_start_vector),
        .din  (items),
        .dout (pw_finish_self_item)
    );

    // =====================================================================
    // 装填判定
    // =====================================================================

    // 仅在握手当拍判一次, 即使握手被刷新, 也依然保持装填的 valid 和荷载的数据
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_sdtlb_need <= 1'b0;
        end
        else if (pw_finish_en) begin
            fill_sdtlb_need <= (pw_finish_item.err == '0)         &
                               !pw_finish_self_item.pte_hit &
                               !pw_finish_self_item.flushed;
        end
    end

    assign fill_sdtlb_valid = (state == S_FILL) & fill_sdtlb_need;

    // 需要装填时, 标记固定在装填实际握手拍
    // 无需装填时, 进入 FILL 第一拍就发标记
    assign pw_finish_mark_en = (state == S_FILL) & (!fill_sdtlb_need | fill_sdtlb_ready);

    assign fill_sdtlb_tag_item  = pw_finish_mark_item.tag_item;
    assign fill_sdtlb_data_item = pw_finish_mark_item.data_item;

    // =====================================================================
    // 状态机
    // =====================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE;
        end
        else begin
            case (state)
                S_IDLE: begin
                    if (pw_finish_en) begin
                        state <= S_FILL;
                    end
                end

                S_FILL: begin
                    if (fill_sdtlb_en || !fill_sdtlb_need) begin
                        state <= S_IDLE;
                    end
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

    assign pw_finish_ready = (state == S_IDLE);

    always_ff @(posedge clk) begin
        if (pw_finish_en) begin
            pw_finish_mark_item <= pw_finish_item;
        end
    end

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // fill_sdtlb: valid 拉高后不撤销, 荷载稳定; 等待期间来 flush 也不撤
    `assert_clk(a_fill_valid_hold, ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> fill_sdtlb_valid))
    `assert_clk(a_fill_item_stable, ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> $stable({fill_sdtlb_tag_item, fill_sdtlb_data_item})))

    // pw_finish 从 SDPWU 进来: valid 拉高后到握手前不能撤销, 荷载保持不变
    `assert_clk(a_pw_finish_valid_hold,  ((pw_finish_valid & !pw_finish_ready) |=> pw_finish_valid))
    `assert_clk(a_pw_finish_item_stable, ((pw_finish_valid & !pw_finish_ready) |=> $stable(pw_finish_item)))

    // ready 只在 IDLE 为 1
    `assert_clk(a_pw_finish_ready_only_idle, (pw_finish_ready |-> (state == S_IDLE)))

    // =====================================================================
    // 装填
    // =====================================================================
    // 一次 PTE 只装填一次: 握手成功当拍就离开 FILL
    `assert_clk(a_fill_en_once, ((fill_sdtlb_valid & fill_sdtlb_ready) |=> (state == S_IDLE)))

    // =====================================================================
    // 标记
    // =====================================================================
    // mark_en 当拍一定在 S_FILL, 且只有 1 拍
    `assert_clk(a_pw_finish_mark_in_fill, (pw_finish_mark_en |-> (state == S_FILL)))
    `assert_clk(a_pw_finish_mark_single_cycle, (pw_finish_mark_en |=> !pw_finish_mark_en))
    // 需要装填时, mark 只在装填实际握手拍发出; 不需要装填时, 进入 FILL 当拍就发
    `assert_clk(a_mark_on_fill_hs,
                ((pw_finish_mark_en & fill_sdtlb_need) |-> fill_sdtlb_en))
    `assert_clk(a_fill_hs_marks, (fill_sdtlb_en |-> pw_finish_mark_en))
    `assert_clk(a_mark_no_fill,
                (((state == S_FILL) & !fill_sdtlb_need) |-> pw_finish_mark_en))

    // 锁存的 start 向量必然 one-hot
    `assert_clk(a_pw_finish_mark_start_onehot,
                (pw_finish_mark_en |-> $onehot(pw_finish_mark_item.sdpwu_start_item.sdmq_start_vector)))
`endif

endmodule

`default_nettype wire
