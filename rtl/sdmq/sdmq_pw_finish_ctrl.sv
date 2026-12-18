`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdmq_pw_finish_ctrl
import sdecoder_pkg::*;
(
    input  logic                    clk,
    input  logic                    rst_n,

    // Page Walk 结束: 与 SDPWU_TOP 握手, 本模块是握手的从方
    input  logic                    pw_finish_valid,
    output logic                    pw_finish_ready,
    input  SDPWU_FINISH_t           pw_finish_item,

    // 条目内容: 用 pw_finish_mark_item.sdmq_start_vector 选出本次发起 Page Walk 的条目
    input  SDMQ_ITEM_t              items               [SDMQ_DEPTH],

    // 标记条目: 握手拍锁存的边带 + 1 拍使能, 由 sdmq_items 分发给各个条目
    output SDPWU_FINISH_t           pw_finish_mark_item,
    output logic                    pw_finish_mark_en,

    // 装填 SDTLB: 与 sdtlb 的 fill_* 握手
    output logic                    fill_sdtlb_valid,
    input  logic                    fill_sdtlb_ready,
    output SDTLB_FILL_ITEM_t        fill_sdtlb_item
);

    typedef enum logic [1:0] {
        S_IDLE,
        S_FILL,
        S_ISSUE_MARK
    } State_e;

    State_e         state;

    SDMQ_ITEM_t     pw_finish_self_item;
    logic           fill_sdtlb_need;

    wire pw_finish_en  = pw_finish_valid & pw_finish_ready;
    wire fill_sdtlb_en = fill_sdtlb_valid & fill_sdtlb_ready;

    // =====================================================================
    // 发起条目: 用进来的 PTE 的 start 向量选出本次 Page Walk 的 self 条目 (one-hot, 无效时为全 0)
    //   只在 PTE 握手当拍被采样 (那一拍 `pw_finish_item` 一定有效), 其余拍的输出不用
    // =====================================================================
    sdmq_items_mux u_self_item_mux (
        .sel        (pw_finish_item.sdmq_start_vector     ),
        .items      (items                                ),
        .item       (pw_finish_self_item                  )
    );

    // =====================================================================
    // 装填判定: 握手当拍判一次, 判据里的 flushed / pw_finish_hit 取当前值
    // =====================================================================
    // 握手后 valid 要一直保持到握手完成, 所以判定不能每拍重算 (等待期间来 flush 也不撤销)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_sdtlb_need <= 1'b0;
        end
        else if (pw_finish_en) begin
            fill_sdtlb_need <= (pw_finish_item.err == '0)         &
                               !pw_finish_self_item.pw_finish_hit &
                               !pw_finish_self_item.flushed;
        end
    end

    assign fill_sdtlb_valid = (state == S_FILL) & fill_sdtlb_need;

    always_comb begin
        fill_sdtlb_item.tag_item.pa_base      = pw_finish_mark_item.pa_base;
        fill_sdtlb_item.tag_item.pa_up        = pw_finish_mark_item.pa_up;
        fill_sdtlb_item.data_item.eid         = pw_finish_mark_item.eid;
        fill_sdtlb_item.data_item.token_id    = pw_finish_mark_item.token_id;
        fill_sdtlb_item.data_item.token_value = pw_finish_mark_item.token_value;
        fill_sdtlb_item.data_item.s_pfn       = pw_finish_mark_item.s_pfn;
    end

    // =====================================================================
    // 输出
    // =====================================================================
    assign pw_finish_ready   = (state == S_IDLE);
    assign pw_finish_mark_en = (state == S_ISSUE_MARK);

    // =====================================================================
    // 握手拍锁存边带信息
    // =====================================================================
    always_ff @(posedge clk) begin
        if (pw_finish_en) begin
            pw_finish_mark_item <= pw_finish_item;
        end
    end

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
                        state <= S_ISSUE_MARK;
                    end
                end

                S_ISSUE_MARK: begin
                    state <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

`ifdef ASSERT_ON
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // fill_sdtlb: valid 拉高后不撤销, 荷载稳定; 等待期间来 flush 也不撤
    `assert_clk(a_fill_valid_hold, ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> fill_sdtlb_valid))
    `assert_clk(a_fill_item_stable, ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> $stable(fill_sdtlb_item)))

    // pw_finish 从 SDPWU 进来: valid 拉高后到握手前不能撤销, 荷载保持不变
    `assert_clk(a_pw_finish_valid_hold,  ((pw_finish_valid & !pw_finish_ready) |=> pw_finish_valid))
    `assert_clk(a_pw_finish_item_stable, ((pw_finish_valid & !pw_finish_ready) |=> $stable(pw_finish_item)))

    // ready 只在 IDLE 为 1
    `assert_clk(a_pw_finish_ready_only_idle, (pw_finish_ready |-> (state == S_IDLE)))

    // =====================================================================
    // 装填
    // =====================================================================
    // 一次 PTE 只装填一次: 握手成功当拍就离开 FILL
    `assert_clk(a_fill_en_once, ((fill_sdtlb_valid & fill_sdtlb_ready) |=> (state == S_ISSUE_MARK)))

    // =====================================================================
    // 标记
    // =====================================================================
    // mark_en 只有 1 拍
    `assert_clk(a_pw_finish_mark_single_cycle, ((state == S_ISSUE_MARK) |=> (state == S_IDLE)))

    // 锁存的 start 向量必然 one-hot
    `assert_clk(a_pw_finish_mark_start_onehot,
                (pw_finish_mark_en |-> $onehot(pw_finish_mark_item.sdmq_start_vector)))
`endif

endmodule

`default_nettype wire
