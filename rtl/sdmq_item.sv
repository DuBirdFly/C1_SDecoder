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
    input  SDTLB_REQ_ITEM_t                 apply_item,

    // 弹出
    output logic                            pop_valid,
    input  logic                            pop_ready,

    // Page Walk 开始 (item 是握手的从方):
    //   pw_start_ready: 当前条目是 Page Walk 的候选 (组合逻辑); 置 1 后可能因为
    //                   "置无效" 或 "被别人的 PTE 命中" 而自行撤销为 0
    //   pw_start_valid: 顶层选本条目发起 Page Walk 时发来的单拍 valid (本次握手当拍有效)
    output logic                            pw_start_ready,
    input  logic                            pw_start_valid,

    // Page Walk 结束
    input  logic                            pw_finish_en,
    input  logic                            pw_finish_self,
    input  SDPWU_FINISH_t                   pw_finish_item,

    // 置无效 (刷新)
    input  logic                            inv_en,
    input  logic                            inv_all,
    input  logic                            inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]        inv_sel_pa,

    // 输出条目的内容
    output SDMQ_ITEM_t                      item
);

    logic inv_sel_match;
    logic pw_finish_match;
    logic pw_finish_match_raw;

    wire pop_en = pop_valid & pop_ready;

    wire page_walk_idle = !item.pw_start & !item.pw_finish;
    wire page_walk_busy =  item.pw_start & !item.pw_finish;
    wire page_walk_done =  item.pw_start &  item.pw_finish;

    // 无论是段式还是页式, 都按段式 (32GB) 进行刷新
    assign inv_sel_match = (
        item.req_pa [PA_HIGH_LSB +: PA_HIGH_WIDTH] ==
        inv_sel_pa  [PA_UP_WIDTH +: PA_HIGH_WIDTH]
    );

    // 置无效只对有效条目生效: 无效条目的 flushed 没意义, apply 时也会被清 0
    wire inv_hit_en = inv_en & (inv_all | (inv_sel & inv_sel_match)) & item.valid;

    pa_in_range_match u_pte_range_match (
        .tag_pa_base    (pw_finish_item.pa_base),
        .tag_pa_up      (pw_finish_item.pa_up),
        .pa             (item.req_pa[PA_WIDTH-1:PA_BASE_LSB]),
        .match          (pw_finish_match_raw)
    );

    // 只有有效条目参与 PTE 的 CAM 比较: 已弹出条目的 req_pa 是残留值, 不能算命中
    assign pw_finish_match = pw_finish_match_raw & item.valid;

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
            item.flushed <= 1'b0;
        end
        else if (inv_hit_en) begin
            item.flushed <= 1'b1;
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
        else if (pw_finish_en & pw_finish_self) begin
            item.pw_finish <= 1'b1;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            item.pw_finish_hit <= 1'b0;
        end
        else if (apply_en) begin
            item.pw_finish_hit <= 1'b0;
        end
        else if (pw_finish_en & (pw_finish_item.err == '0) & pw_finish_match) begin
            item.pw_finish_hit <= 1'b1;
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
        if (pw_finish_en) begin
            if (pw_finish_self | ((pw_finish_item.err == '0) & pw_finish_match)) begin
                item.pw_pa_base         <= pw_finish_item.pa_base;
                item.pw_eid             <= pw_finish_item.eid;
                item.pw_token_id        <= pw_finish_item.token_id;
                item.pw_token_value     <= pw_finish_item.token_value;
                item.pw_s_pfn           <= pw_finish_item.s_pfn;
                item.pw_err             <= pw_finish_item.err;
            end
        end
    end

    // =====================================================================
    // 允许发起 Page Walk 的条件 (与下面弹出条件的 hit / flushed 取反, 二者互斥)
    // =====================================================================
    always_comb begin
        pw_start_ready = 1'b0;
        if (item.valid & page_walk_idle & !item.pw_finish_hit & !item.flushed) begin
            pw_start_ready = 1'b1;
        end
    end

    // =====================================================================
    // 允许 pop 的条件
    // =====================================================================
    always_comb begin
        pop_valid = 1'b0;
        if (item.valid & !page_walk_busy) begin
            if (item.pw_finish_hit | item.flushed | page_walk_done) begin
                pop_valid = 1'b1;
            end
        end
    end

`ifdef ASSERT_ON
    // =====================================================================
    // 握手协议
    // =====================================================================
    // pop_valid 是握手的 valid: 拉起后不能撤销, 要么当拍握手, 要么一直保持到握手为止
    `assert_clk(a_pop_valid_hold, ((pop_valid & !pop_ready) |=> pop_valid))

    // pw_start_valid 是握手当拍打来的, 只能打到已经 ready 的条目上
    `assert_clk(a_pw_start_valid_on_ready, (pw_start_valid |-> pw_start_ready))

    // =====================================================================
    // 事件只作用于有效条目
    // =====================================================================
    // 申请只能落在无效条目上; 其余事件只能落在有效条目上
    `assert_clk(a_apply_on_invalid, (apply_en |-> !item.valid))
    `assert_clk(a_pop_on_valid, (pop_en |-> item.valid))
    `assert_clk(a_pw_finish_self_on_valid, ((pw_finish_en & pw_finish_self) |-> item.valid))

    // =====================================================================
    // Page Walk 状态一致性
    // =====================================================================
    // 发起只能给空闲条目; 完成只针对在途的 Page Walk
    `assert_clk(a_pw_start_not_busy, (pw_start_valid |-> !page_walk_busy))
    `assert_clk(a_pw_finish_self_busy, ((pw_finish_en & pw_finish_self) |-> page_walk_busy))

    // pw_finish 不可能先于 pw_start 出现 (pw_start 为 0 时 pw_finish 必须为 0)
    `assert_clk(a_pw_finish_needs_start, (item.pw_finish |-> item.pw_start))

`endif

endmodule

`default_nettype wire
