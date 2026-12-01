`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdmq_entry
import sdecoder_pkg::*;
#(
    parameter int unsigned ITEM_IDX = 0     // 本条目在 SDMQ 中的编号
)(
    input  logic                            clk,
    input  logic                            rst_n,

    // 装填: 每个条目最多被一笔未命中请求装填
    input  logic                            fill_en,
    input  SDTLB_REQ_ITEM_t                 fill_req_item,

    // 弹出
    input  logic                            pop_en,

    // Page Walk
    input  logic                            pw_start_en,
    input  logic                            pw_finish_en,
    input  SDPWU_FINISH_t                   pw_finish_item,

    // 置无效 (刷新): 只作用于有效条目, 粒度 PA[47:35]
    input  logic                            inv_en,
    input  logic                            inv_all,
    input  logic                            inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]        inv_sel_pa,

    output SDMQ_ITEM_t                      sdmq_item,
    output logic                            page_walk_busy,
    output logic                            inv_hit,

    // 本拍 finish / PTE 命中的结果, 给顶层汇总成 finish_idx / pte_match_vec
    output logic                            pw_finish_self,
    output logic                            pte_match
);

    // 置无效比较的 32GB 段号 PA[47:35]
    wire [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] item_pa_high =
        sdmq_item.req_pa[PA_WIDTH-1:PA_HIGH_LSB];
    wire [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] inv_sel_pa_high =
        inv_sel_pa[PA_BASE_WIDTH-1:PA_UP_WIDTH];

    // 本次 finish 是否是本条目发起的
    assign pw_finish_self = pw_finish_en &&
                            (pw_finish_item.sdmq_idx == SDMQ_IDX_WIDTH'(ITEM_IDX));

    // PTE 合法: hit 且没有错误位
    wire pte_ok = pw_finish_en && pw_finish_item.hit && (pw_finish_item.err == '0);

    // PTE 覆盖范围 [pa_base, pa_up] 是否命中本条目的 PA
    // 比较口径同 SDTLB Tag: PA[47:35] 相等, 且 PA[34:30] 落在 [pa_base[4:0], pa_up]
    wire pte_range_hit =
        (sdmq_item.req_pa[PA_WIDTH-1:PA_HIGH_LSB] ==
         pw_finish_item.pa_base[PA_BASE_WIDTH-1:PA_UP_WIDTH]) &&
        (sdmq_item.req_pa[PA_BASE_LSB +: PA_UP_WIDTH] >=
         pw_finish_item.pa_base[PA_UP_WIDTH-1:0]) &&
        (sdmq_item.req_pa[PA_BASE_LSB +: PA_UP_WIDTH] <=
         pw_finish_item.pa_up);

    assign pte_match = sdmq_item.valid && pte_ok && pte_range_hit;

    assign page_walk_busy = sdmq_item.page_walk_start && ~sdmq_item.page_walk_finish;
    assign inv_hit        = sdmq_item.valid && inv_en &&
                            (inv_all || (inv_sel && (item_pa_high == inv_sel_pa_high)));

    // =====================================================================
    // 控制类字段
    // =====================================================================

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sdmq_item.valid            <= 1'b0;
            sdmq_item.flushed          <= 1'b0;
            sdmq_item.page_walk_start  <= 1'b0;
            sdmq_item.page_walk_finish <= 1'b0;
            sdmq_item.page_walk_err    <= '0;
            sdmq_item.pte_hit          <= 1'b0;
        end
        else if (fill_en) begin
            sdmq_item.valid            <= 1'b1;
            sdmq_item.flushed          <= 1'b0;
            sdmq_item.page_walk_start  <= 1'b0;
            sdmq_item.page_walk_finish <= 1'b0;
            sdmq_item.page_walk_err    <= '0;
            sdmq_item.pte_hit          <= 1'b0;
        end
        else if (pop_en) begin
            sdmq_item.valid <= 1'b0;
        end
        else begin
            if (pw_start_en) begin
                sdmq_item.page_walk_start <= 1'b1;
            end

            if (pw_finish_self) begin
                sdmq_item.page_walk_finish <= 1'b1;
                sdmq_item.page_walk_err    <= pte_ok ? '0 : pw_finish_item.err;
            end

            if (pte_match) begin
                sdmq_item.pte_hit <= 1'b1;
            end

            if (inv_hit) begin
                sdmq_item.flushed <= 1'b1;
            end
        end
    end

    // =====================================================================
    // 数据类字段
    // =====================================================================

    always_ff @(posedge clk) begin
        if (fill_en) begin
            sdmq_item.req_pa               <= fill_req_item.pa;
            sdmq_item.req_id               <= fill_req_item.id;
            sdmq_item.pte_hit_pa_base      <= '0;
            sdmq_item.pte_hit_eid          <= '0;
            sdmq_item.pte_hit_token_id     <= '0;
            sdmq_item.pte_hit_token_value  <= '0;
            sdmq_item.pte_hit_s_pfn        <= '0;
        end
        else if (pte_match && !sdmq_item.pte_hit) begin
            // 设计方案要求: 已 pte_hit 的条目保留"先写入"的那份 pte_hit_*
            sdmq_item.pte_hit_pa_base      <= pw_finish_item.pa_base;
            sdmq_item.pte_hit_eid          <= pw_finish_item.eid;
            sdmq_item.pte_hit_token_id     <= pw_finish_item.token_id;
            sdmq_item.pte_hit_token_value  <= pw_finish_item.token_value;
            sdmq_item.pte_hit_s_pfn        <= pw_finish_item.s_pfn;
        end
    end

`ifdef ASSERT_ON
    // 装填 / 弹出 / 事件只作用于该作用的条目
    `assert_clk(a_fill_on_invalid, (fill_en |-> !sdmq_item.valid))
    `assert_clk(a_pop_on_valid, (pop_en |-> sdmq_item.valid))
    `assert_clk(a_pw_start_on_valid, (pw_start_en |-> sdmq_item.valid))
    `assert_clk(a_pw_start_not_busy, (pw_start_en |-> !page_walk_busy))
    `assert_clk(a_pw_finish_self_on_valid, (pw_finish_self |-> sdmq_item.valid))
    `assert_clk(a_pw_finish_self_busy, (pw_finish_self |-> page_walk_busy))
    `assert_clk(a_pte_match_on_valid, (pte_match |-> sdmq_item.valid))
    `assert_clk(a_inv_hit_on_valid, (inv_hit |-> sdmq_item.valid))

    // 有效条目的输出不能有 X
    `assert_x_value(a_item_x, sdmq_item.valid, sdmq_item)
`endif

endmodule

`default_nettype wire
