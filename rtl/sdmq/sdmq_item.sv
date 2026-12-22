`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdmq_item
import sdecoder_pkg::*;
(
    input  logic                            clk,
    input  logic                            rst_n,

    // 申请
    input  logic                            apply_en,
    input  logic                            apply_flushed,       // 申请当拍恰好被软件刷新命中
    input  logic                            apply_pte_hit, // 申请当拍恰好被当拍 PTE 命中
    input  SDTLB_REQ_ITEM_t                 apply_item,

    // 弹出
    output logic                            pop_valid,
    input  logic                            pop_ready,

    // Page Walk 开始 (item 是握手的从方):
    output logic                            pw_start_ready,
    input  logic                            pw_start_valid,

    // Page Walk 结束
    input  logic                            pw_finish_mark_en,
    input  logic                            pw_finish_mark_self,
    input  SDPWU_FINISH_t                   pw_finish_mark_item,

    // 置无效 (刷新)
    input  logic                            flush_en,
    input  logic                            flush_all,
    input  logic                            flush_sel,
    input  logic [PA_BASE_WIDTH-1:0]        flush_sel_pa,

    // 条目的内容
    output SDMQ_ITEM_t                      item
);

    logic flush_sel_match;
    logic pw_finish_match;
    wire  pw_finish_match_high_equal;
    wire  pw_finish_match_low_range;

    wire pop_en = pop_valid & pop_ready;

    wire page_walk_idle = !item.pw_start & !item.pw_finish;
    wire page_walk_busy =  item.pw_start & !item.pw_finish;
    wire page_walk_done =  item.pw_start &  item.pw_finish;

    // 无论是段式还是页式, 都按段式 (32GB) 进行刷新
    sdecoder_pa_match_high_equal u_flush_match (
        .pa_base        (flush_sel_pa   ),
        .pa             (item.req_pa    ),
        .match          (flush_sel_match)
    );

    sdecoder_pa_match_high_equal u_pte_match_high_equal (
        .pa_base        (pw_finish_mark_item.tag_item.pa_base),
        .pa             (item.req_pa    ),
        .match          (pw_finish_match_high_equal)
    );

    sdecoder_pa_match_low_range u_pte_match_low_range (
        .pa_base        (pw_finish_mark_item.tag_item.pa_base),
        .pa_up          (pw_finish_mark_item.tag_item.pa_up),
        .pa             (item.req_pa    ),
        .match          (pw_finish_match_low_range)
    );

    assign pw_finish_match = pw_finish_match_high_equal & pw_finish_match_low_range;

    // =====================================================================
    // 控制类字段
    // =====================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            item.valid <= 1'b0;
        end
        else if (apply_en) begin
            item.valid <= 1'b1;
        end
        else if (pop_en) begin
            item.valid <= 1'b0;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            item.flushed <= 1'b0;
        end
        else if (apply_en) begin
            if (apply_flushed) begin
                item.flushed <= 1'b1;
            end
            else begin
                item.flushed <= 1'b0;
            end
        end
        else if (flush_en & item.valid) begin
            if (flush_all | (flush_sel & flush_sel_match)) begin
                item.flushed <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            item.pw_start <= 1'b0;
        end
        else if (apply_en) begin
            item.pw_start <= 1'b0;
        end
        else if (pw_start_valid & pw_start_ready) begin
            item.pw_start <= 1'b1;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            item.pw_finish <= 1'b0;
        end
        else if (apply_en) begin
            item.pw_finish <= 1'b0;
        end
        else if (pw_finish_mark_en & pw_finish_mark_self) begin
            item.pw_finish <= 1'b1;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            item.pte_hit <= 1'b0;
        end
        else if (apply_en) begin
            if (apply_pte_hit) begin
                item.pte_hit <= 1'b1;
            end
            else begin
                item.pte_hit <= 1'b0;
            end
        end
        else if (pw_finish_mark_en) begin
            if (item.valid & (pw_finish_mark_item.err == '0) & pw_finish_match) begin
                item.pte_hit <= 1'b1;
            end
        end
    end

    // =====================================================================
    // 数据类字段
    // =====================================================================
    always_ff @(posedge clk) begin
        if (apply_en) begin
            item.req_pa     <= apply_item.pa;
            item.req_id     <= apply_item.id;
        end
    end

    always_ff @(posedge clk) begin
        if (pw_finish_mark_en) begin
            if (pw_finish_mark_self |
                apply_pte_hit |
                (item.valid & (pw_finish_mark_item.err == '0) & pw_finish_match)
            ) begin
                item.pw_pa_base      <= pw_finish_mark_item.tag_item.pa_base;
                item.pw_eid          <= pw_finish_mark_item.data_item.eid;
                item.pw_handle_id    <= pw_finish_mark_item.data_item.handle_id;
                item.pw_handle_value <= pw_finish_mark_item.data_item.handle_value;
                item.pw_s_pfn        <= pw_finish_mark_item.data_item.s_pfn;
                item.pw_err          <= pw_finish_mark_item.err;
            end
        end
    end

    // =====================================================================
    // 允许发起 Page Walk 的条件 (与下面弹出条件的 hit / flushed 取反, 二者互斥)
    // =====================================================================
    always_comb begin
        pw_start_ready = 1'b0;
        if (item.valid & page_walk_idle & !item.pte_hit & !item.flushed) begin
            pw_start_ready = 1'b1;
        end
    end

    // =====================================================================
    // 允许 pop 的条件
    // =====================================================================
    always_comb begin
        pop_valid = 1'b0;
        if (item.valid & !page_walk_busy) begin
            if (item.pte_hit | item.flushed | page_walk_done) begin
                pop_valid = 1'b1;
            end
        end
    end

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // pop_valid 是握手的 valid: 拉起后不能撤销, 要么当拍握手, 要么一直保持到握手为止
    `assert_clk(a_pop_valid_hold, ((pop_valid & !pop_ready) |=> pop_valid))
    // 注: 条目级 pop_valid 是 "可弹出候选" 标志, item 在等待期间仍可能被 PTE 标记更新;
    //     对外弹出荷载的稳定性由 sdmq_pop_ctrl 寄存后保证 (见其 a_pop_item_stable)
    //     [TODO] 也许让 sdmq_valid 本身来控制更好?

    // pw_start_valid 是握手当拍打来的, 只能打到已经 ready 的条目上
    `assert_clk(a_pw_start_valid_on_ready, (pw_start_valid |-> pw_start_ready))

    // =====================================================================
    // 事件只作用于有效条目
    // =====================================================================
    // 申请只能落在无效条目上; 其余事件只能落在有效条目上
    `assert_clk(a_apply_on_invalid, (apply_en |-> !item.valid))
    `assert_clk(a_pop_on_valid, (pop_en |-> item.valid))
    `assert_clk(a_pw_finish_mark_self_on_valid, ((pw_finish_mark_en & pw_finish_mark_self) |-> item.valid))

    // [TODO] 断言发起 Page Walk 的 SDMQ 条目在收到 pw_finish_item 时, 如果 pw_finish_item 没有 err,
    //        则 req_pa 一定在 pa_base 和 pa_up 的范围内


    // =====================================================================
    // Page Walk 状态一致性
    // =====================================================================
    // 发起只能给空闲条目; 完成只针对在途的 Page Walk
    `assert_clk(a_pw_start_not_busy, (pw_start_valid |-> !page_walk_busy))
    `assert_clk(a_pw_finish_mark_self_busy, ((pw_finish_mark_en & pw_finish_mark_self) |-> page_walk_busy))

    // pw_finish 不可能先于 pw_start 出现 (pw_start 为 0 时 pw_finish 必须为 0)
    `assert_clk(a_pw_finish_needs_start, (item.pw_finish |-> item.pw_start))

    // =====================================================================
    // 断言: 同拍 flush_en / pw_finish_mark_en 命中在途 apply 时的接口约定
    // =====================================================================

    // apply_flushed 为 1 时, apply_en 和 flush_en 必然是 1
    `assert_clk(a_apply_flushed_contract, (apply_flushed |-> (apply_en & flush_en)))

    // apply_pte_hit 为 1 时, apply_en / pw_finish_mark_en 为 1 且 PTE 结果无错
    `assert_clk(
        a_apply_pte_hit_contract,
        (apply_pte_hit |-> (apply_en & pw_finish_mark_en & (pw_finish_mark_item.err == '0)))
    )

`endif

endmodule

`default_nettype wire
