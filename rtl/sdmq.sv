`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SDMQ: SDecoder 的未命中队列 (见设计方案 "SDMQ" 一节)
//   - 接收 SDTLB 的 cam0 / cam1 未命中请求, 同拍最多接收 2 个
//   - 用年龄矩阵管理条目, 按年龄给 SDPWU_TOP 发 Page Walk 请求, 给 SLMD_CALC_SDMQ 弹条目
//   - 接收 Page Walk 结果, 做 PTE 命中比较并回填 SDTLB
//   - 接收 SDIOR 的置无效 (刷新) 命令
//
// 实现要点:
//   1. 条目有效位 / flushed / page_walk_start / page_walk_finish / pte_hit / page_walk_err
//      是控制类字段, 带复位; req_pa / req_id / pte_hit_* 是数据类字段, 不带复位.
//   2. 年龄矩阵不随弹出更新 (弹出只清 valid), 条目重新装填时由 age_matrix 重写它那一行.
//   3. 弹出 / 发起 Page Walk 各有一个单条目输出寄存器:
//      - 年龄选择器组合选出最老候选, 但一旦 sdmq_pop_valid / sdmq_pw_valid 拉高,
//        输出荷载就必须保持到握手完成 (valid-ready 约定);
//      - 输出寄存器在握手当拍可以直接装载下一笔, 同时把刚被消费的条目从候选里屏蔽掉.
//   4. 回填 SDTLB 是一笔 "可选" 的旁路写:
//      - 只在 pwu_finish 当拍判断, 条件见设计方案 "装填 SDTLB";
//      - SDTLB 在 inv_busy 期间 fill_ready = 0, 本拍就不发 fill (装填丢掉, 下次再 miss 重新走
//        Page Walk 即可). 这样不会让一笔装填跨过 flush 排队, 避免把已刷掉的旧映射装回去.
module sdmq
import sdecoder_pkg::*;
(
    // =====================================================================
    // Clock & Reset
    // =====================================================================
    input  logic                                clk,
    input  logic                                rst_n,

    // =====================================================================
    // SDTLB 未命中请求 (CAM0 / CAM1): 单拍, 两路可同拍
    // =====================================================================
    input  logic                                cam0_miss_en,
    input  SDTLB_REQ_ITEM_t                     cam0_miss_item,

    input  logic                                cam1_miss_en,
    input  SDTLB_REQ_ITEM_t                     cam1_miss_item,

    // =====================================================================
    // SDMQ 将满: 还剩 0 或 1 个空闲条目时拉高, 顶层据此同时反压两路 cam 请求
    // 注: SDMQ 的有效深度是 SDMQ_DEPTH - 1
    // =====================================================================
    output logic                                almost_full,

    // =====================================================================
    // 装填 SDTLB: 与 sdtlb 的 fill_* 握手
    // =====================================================================
    output logic                                fill_valid,
    input  logic                                fill_ready,
    output SDTLB_FILL_ITEM_t                    fill_item,

    // =====================================================================
    // 弹出可响应的最老条目: 与 SLMD_CALC_SDMQ 握手
    // =====================================================================
    output logic                                sdmq_pop_valid,
    input  logic                                sdmq_pop_ready,
    output SDMQ_ITEM_t                          sdmq_pop_item,

    // =====================================================================
    // 发起 Page Walk: 与 SDPWU_CTRL 握手
    // =====================================================================
    output logic                                sdmq_pw_valid,
    input  logic                                sdmq_pw_ready,
    output SDPWU_START_t                        sdmq_pw_item,

    // =====================================================================
    // Page Walk 结束: 与 SDPWU_TOP 握手
    // =====================================================================
    input  logic                                pwu_finish_valid,
    output logic                                pwu_finish_ready,
    input  SDPWU_FINISH_t                       pwu_finish_item,

    // =====================================================================
    // 置无效 (刷新): 来自 SDIOR
    // =====================================================================
    input  logic                                inv_en,
    input  logic                                inv_all,
    input  logic                                inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]            inv_sel_pa
);

    // =====================================================================
    // 参数 / 本地信号
    // =====================================================================

    localparam int unsigned ITEM_DEPTH = SDMQ_DEPTH;
    localparam int unsigned CNT_WIDTH  = $clog2(ITEM_DEPTH + 1);

    localparam logic [ITEM_DEPTH-1:0] ONE_HOT_LSB = 1'b1;

    // SDMQ 条目
    SDMQ_ITEM_t                     item [ITEM_DEPTH];

    // 条目的控制位 (组合展开, 方便做候选 / 年龄选择)
    logic [ITEM_DEPTH-1:0]          valid_vec;
    logic [ITEM_DEPTH-1:0]          flushed_vec;
    logic [ITEM_DEPTH-1:0]          page_walk_finish_vec;
    logic [ITEM_DEPTH-1:0]          page_walk_busy_vec;
    logic [ITEM_DEPTH-1:0]          pte_hit_vec;
    logic [ITEM_DEPTH-1:0]          inv_hit_vec;
    logic [ITEM_DEPTH-1:0]          pte_match_vec;

    // 装填
    logic [ITEM_DEPTH-1:0]          fill0_pos;
    logic [ITEM_DEPTH-1:0]          fill1_pos;
    logic [ITEM_DEPTH-1:0]          fill_vec;
    logic                           fill0;
    logic                           fill1;
    logic [1:0]                     fill_num;

    // 年龄矩阵
    logic [ITEM_DEPTH-1:0]          age_matrix [ITEM_DEPTH-1:0];

    // 弹出 (SDMQ -> SLMD_CALC_SDMQ)
    logic [ITEM_DEPTH-1:0]          pop_cand_vec;
    logic [ITEM_DEPTH-1:0]          pop_cand_eff;
    logic [ITEM_DEPTH-1:0]          pop_oldest_vec;
    logic                           pop_buf_valid;
    SDMQ_ITEM_t                     pop_buf_item;
    logic [ITEM_DEPTH-1:0]          pop_buf_idx;
    logic                           pop_issue;
    SDMQ_ITEM_t                     pop_sel_item;

    // 发起 Page Walk (SDMQ -> SDPWU_CTRL)
    logic [ITEM_DEPTH-1:0]          pw_cand_vec;
    logic [ITEM_DEPTH-1:0]          pw_cand_eff;
    logic [ITEM_DEPTH-1:0]          pw_oldest_vec;
    logic                           pw_buf_valid;
    SDPWU_START_t                   pw_buf_item;
    logic [ITEM_DEPTH-1:0]          pw_buf_idx;
    logic                           pw_issue;
    SDPWU_START_t                   pw_sel_item;

    // Page Walk 结果
    logic [ITEM_DEPTH-1:0]          finish_idx;
    logic                           finish_entry_valid;
    logic                           finish_entry_busy;
    logic                           finish_entry_finished;
    logic                           finish_entry_pte_hit;
    logic                           finish_entry_flushed;
    logic                           pte_ok;
    logic                           fill_cond;

    // 占用计数 / 将满
    logic [CNT_WIDTH-1:0]           occupy_cnt;

    // =====================================================================
    // 条目控制位展开
    // =====================================================================

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < ITEM_DEPTH; genvar_i++) begin : g_item_wires
            // 条目 PA[47:30] (req_pa 只有 PA[46:0])
            wire [PA_BASE_WIDTH-1:0] item_pa_base =
                {1'b0, item[genvar_i].req_pa[PA_MEM_WIDTH-1:PA_BASE_LSB]};

            assign valid_vec[genvar_i]             = item[genvar_i].valid;
            assign flushed_vec[genvar_i]           = item[genvar_i].flushed;
            assign page_walk_finish_vec[genvar_i]  = item[genvar_i].page_walk_finish;
            assign page_walk_busy_vec[genvar_i]    = item[genvar_i].page_walk_start &&
                                                     ~item[genvar_i].page_walk_finish;
            assign pte_hit_vec[genvar_i]           = item[genvar_i].pte_hit;

            // 置无效 (刷新) 只作用于有效条目; 粒度 PA[47:30]
            assign inv_hit_vec[genvar_i] = item[genvar_i].valid && inv_en &&
                                           (inv_all ||
                                            (inv_sel && (item_pa_base == inv_sel_pa)));

            // Page Walk 返回的 PTE 覆盖范围 [pa_base, pa_up] 是否命中本条目
            // 比较口径同 SDTLB Tag: PA[47:35] 相等, 且 PA[34:30] 落在 [pa_base[4:0], pa_up]
            assign pte_match_vec[genvar_i] = pwu_finish_valid && item[genvar_i].valid &&
                                             (item[genvar_i].req_pa[PA_MEM_WIDTH-1:PA_HIGH_LSB] ==
                                              pwu_finish_item.pa_base[PA_BASE_WIDTH-2:PA_UP_WIDTH]) &&
                                             (item[genvar_i].req_pa[PA_BASE_LSB +: PA_UP_WIDTH] >=
                                              pwu_finish_item.pa_base[PA_UP_WIDTH-1:0]) &&
                                             (item[genvar_i].req_pa[PA_BASE_LSB +: PA_UP_WIDTH] <=
                                              pwu_finish_item.pa_up);
        end
    endgenerate

    // =====================================================================
    // 装填条目
    // =====================================================================

    // cam0 取最低位空闲条目, cam1 取最高位空闲条目; 同拍两笔时 cam1 的条目号更大,
    // 与 age_matrix "同拍装填时条目号大的更年轻" 的口径一致.
    // 注: find_first_zero 的输入口径是 "1 = 占用, 0 = 空闲", 所以这里喂 valid_vec.
    find_first_zero #(
        .A_WIDTH    (ITEM_DEPTH)
    ) u_cam0_free (
        .a          (valid_vec),
        .direction  (1'b0),
        .dec        (fill0_pos),
        .enc        ()
    );

    find_first_zero #(
        .A_WIDTH    (ITEM_DEPTH)
    ) u_cam1_free (
        .a          (valid_vec),
        .direction  (1'b1),
        .dec        (fill1_pos),
        .enc        ()
    );

    // cam0 一定可以装填 (顶层保证有空闲条目); cam1 只有在与 cam0 不相撞时才装填
    assign fill0 = cam0_miss_en && (|fill0_pos);
    assign fill1 = cam1_miss_en && (|fill1_pos) &&
                   !(cam0_miss_en && (fill1_pos == fill0_pos));
    assign fill_vec = (fill0 ? fill0_pos : '0) | (fill1 ? fill1_pos : '0);
    assign fill_num = {1'b0, fill0} + {1'b0, fill1};

    age_matrix #(
        .ITEM_DEPTH (ITEM_DEPTH)
    ) u_age_matrix (
        .clk        (clk),
        .req_pos_1  (fill0 ? fill0_pos : '0),
        .req_pos_2  (fill1 ? fill1_pos : '0),
        .matrix     (age_matrix)
    );

    // =====================================================================
    // 弹出候选 / 发起 Page Walk 候选
    // =====================================================================

    // 弹出候选: valid & !page_walk_busy & (pte_hit | flushed | page_walk_finish)
    // 已经被 PW 输出寄存器占住的条目不弹 (否则可能先被弹出, 又用旧条目号去启动 Page Walk)
    assign pop_cand_vec = valid_vec & ~page_walk_busy_vec &
                          (pte_hit_vec | flushed_vec | page_walk_finish_vec) &
                          ~(pw_buf_valid ? pw_buf_idx : '0);

    // 握手当拍装载下一笔时, 把刚被消费的条目从候选里屏蔽掉
    assign pop_cand_eff = pop_cand_vec &
                          (pop_issue ? ~pop_buf_idx : {ITEM_DEPTH{1'b1}});

    age_matrix_find_oldest #(
        .ITEM_DEPTH (ITEM_DEPTH)
    ) u_pop_oldest (
        .matrix     (age_matrix),
        .item_valid (pop_cand_eff),
        .oldest_vec (pop_oldest_vec)
    );

    always_comb begin
        pop_sel_item = '0;
        for (int i = 0; i < ITEM_DEPTH; i++) begin
            if (pop_oldest_vec[i]) begin
                pop_sel_item = item[i];
            end
        end
    end

    // 发起 Page Walk 候选: valid & !page_walk_busy & !pte_hit & !flushed & !page_walk_finish
    // 同拍被 flush 的条目 / 同拍被 PTE 命中的条目不再发起 Page Walk.
    assign pw_cand_vec = valid_vec & ~page_walk_busy_vec &
                         ~pte_hit_vec & ~flushed_vec & ~page_walk_finish_vec &
                         ~inv_hit_vec &
                         ~(pte_ok ? pte_match_vec : '0);

    assign pw_cand_eff = pw_cand_vec &
                         (pw_issue ? ~pw_buf_idx : {ITEM_DEPTH{1'b1}});

    age_matrix_find_oldest #(
        .ITEM_DEPTH (ITEM_DEPTH)
    ) u_pw_oldest (
        .matrix     (age_matrix),
        .item_valid (pw_cand_eff),
        .oldest_vec (pw_oldest_vec)
    );

    always_comb begin
        pw_sel_item = '0;
        for (int i = 0; i < ITEM_DEPTH; i++) begin
            if (pw_oldest_vec[i]) begin
                pw_sel_item.pa       = {1'b0, item[i].req_pa};
                pw_sel_item.sdmq_idx = SDMQ_IDX_WIDTH'(i);
            end
        end
    end

    // =====================================================================
    // Page Walk 结果 / 装填判断
    // =====================================================================

    assign finish_idx = pwu_finish_valid ?
                        (ONE_HOT_LSB << pwu_finish_item.sdmq_idx) : '0;

    always_comb begin
        finish_entry_valid    = 1'b0;
        finish_entry_busy     = 1'b0;
        finish_entry_finished = 1'b0;
        finish_entry_pte_hit  = 1'b0;
        finish_entry_flushed  = 1'b0;
        for (int i = 0; i < ITEM_DEPTH; i++) begin
            if (finish_idx[i]) begin
                finish_entry_valid    = item[i].valid;
                finish_entry_busy     = item[i].page_walk_start && ~item[i].page_walk_finish;
                finish_entry_finished = item[i].page_walk_finish;
                finish_entry_pte_hit  = item[i].pte_hit;
                finish_entry_flushed  = item[i].flushed;
            end
        end
    end

    // PTE 合法: hit 且没有错误位
    assign pte_ok = pwu_finish_valid && pwu_finish_item.hit &&
                    (pwu_finish_item.err == '0);

    // 设计方案 "装填 SDTLB": !illegal & !pte_hit & !flushed
    // 这里的 pte_hit / flushed 用判定时刻之前的 FF 值, 不含本拍新标记的 PTE 命中
    assign fill_cond = pte_ok && finish_entry_valid && finish_entry_busy &&
                       ~finish_entry_pte_hit && ~finish_entry_flushed;

    // fill_valid 只在 fill_ready 当拍为 1 时拉高: 这是一笔可选的旁路装填,
    // 不跨 inv_busy 排队 (否则 flush 之后会把旧映射装回去).
    assign fill_valid = fill_cond && fill_ready;

    assign fill_item = '{
        tag_item:  '{pa_base: pwu_finish_item.pa_base,
                     pa_up:   pwu_finish_item.pa_up},
        data_item: '{eid:         pwu_finish_item.eid,
                     token_id:    pwu_finish_item.token_id,
                     token_value: pwu_finish_item.token_value,
                     s_pfn:       pwu_finish_item.s_pfn}
    };

    // SDPWU_TOP 的 finish 没有反压 (设计方案: SDMQ 无条件接收), 这里保留握手形式
    assign pwu_finish_ready = 1'b1;

    // =====================================================================
    // 输出寄存器: 弹出 / 发起 Page Walk
    // =====================================================================

    assign pop_issue      = pop_buf_valid && sdmq_pop_ready;
    assign sdmq_pop_valid = pop_buf_valid;
    assign sdmq_pop_item  = pop_buf_item;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pop_buf_valid <= 1'b0;
            pop_buf_idx   <= '0;
        end
        else if (!pop_buf_valid) begin
            pop_buf_valid <= |pop_oldest_vec;
            pop_buf_idx   <= pop_oldest_vec;
        end
        else if (sdmq_pop_ready) begin
            pop_buf_valid <= |pop_oldest_vec;
            pop_buf_idx   <= pop_oldest_vec;
        end
    end

    always_ff @(posedge clk) begin
        if ((!pop_buf_valid || sdmq_pop_ready) && (|pop_oldest_vec)) begin
            pop_buf_item <= pop_sel_item;

            // 装载当拍, 新选中的条目也可能同时被 flush / 被 PTE 命中:
            // 输出寄存器要跟着更新, 这样握手时给出的还是最新的响应判据.
            if (|(inv_hit_vec & pop_oldest_vec)) begin
                pop_buf_item.flushed <= 1'b1;
            end
            if (pte_ok && !pop_sel_item.pte_hit && (|(pte_match_vec & pop_oldest_vec))) begin
                pop_buf_item.pte_hit             <= 1'b1;
                pop_buf_item.pte_hit_pa_base     <= pwu_finish_item.pa_base;
                pop_buf_item.pte_hit_eid         <= pwu_finish_item.eid;
                pop_buf_item.pte_hit_token_id    <= pwu_finish_item.token_id;
                pop_buf_item.pte_hit_token_value <= pwu_finish_item.token_value;
                pop_buf_item.pte_hit_s_pfn       <= pwu_finish_item.s_pfn;
            end
        end
        else if (pop_buf_valid) begin
            // 等待握手期间, 条目的 flushed / pte_hit 状态可能被别的操作改掉
            if (|(inv_hit_vec & pop_buf_idx)) begin
                pop_buf_item.flushed <= 1'b1;
            end
            if (pte_ok && !pop_buf_item.pte_hit && (|(pte_match_vec & pop_buf_idx))) begin
                pop_buf_item.pte_hit             <= 1'b1;
                pop_buf_item.pte_hit_pa_base     <= pwu_finish_item.pa_base;
                pop_buf_item.pte_hit_eid         <= pwu_finish_item.eid;
                pop_buf_item.pte_hit_token_id    <= pwu_finish_item.token_id;
                pop_buf_item.pte_hit_token_value <= pwu_finish_item.token_value;
                pop_buf_item.pte_hit_s_pfn       <= pwu_finish_item.s_pfn;
            end
        end
    end

    assign pw_issue       = pw_buf_valid && sdmq_pw_ready;
    assign sdmq_pw_valid  = pw_buf_valid;
    assign sdmq_pw_item   = pw_buf_item;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pw_buf_valid <= 1'b0;
            pw_buf_idx   <= '0;
        end
        else if (!pw_buf_valid) begin
            pw_buf_valid <= |pw_oldest_vec;
            pw_buf_idx   <= pw_oldest_vec;
        end
        else if (sdmq_pw_ready) begin
            pw_buf_valid <= |pw_oldest_vec;
            pw_buf_idx   <= pw_oldest_vec;
        end
    end

    always_ff @(posedge clk) begin
        if ((!pw_buf_valid || sdmq_pw_ready) && (|pw_oldest_vec)) begin
            pw_buf_item <= pw_sel_item;
        end
    end

    // =====================================================================
    // 条目控制字段
    // =====================================================================

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < ITEM_DEPTH; i++) begin
                item[i].valid            <= 1'b0;
                item[i].flushed          <= 1'b0;
                item[i].page_walk_start  <= 1'b0;
                item[i].page_walk_finish <= 1'b0;
                item[i].page_walk_err    <= '0;
                item[i].pte_hit          <= 1'b0;
            end
        end
        else begin
            for (int i = 0; i < ITEM_DEPTH; i++) begin
                if (fill0 && fill0_pos[i]) begin
                    // 装填: valid 置 1, 其余控制字段清 0
                    item[i].valid            <= 1'b1;
                    item[i].flushed          <= 1'b0;
                    item[i].page_walk_start  <= 1'b0;
                    item[i].page_walk_finish <= 1'b0;
                    item[i].page_walk_err    <= '0;
                    item[i].pte_hit          <= 1'b0;
                end
                else if (fill1 && fill1_pos[i]) begin
                    item[i].valid            <= 1'b1;
                    item[i].flushed          <= 1'b0;
                    item[i].page_walk_start  <= 1'b0;
                    item[i].page_walk_finish <= 1'b0;
                    item[i].page_walk_err    <= '0;
                    item[i].pte_hit          <= 1'b0;
                end
                else if (pop_issue && pop_buf_idx[i]) begin
                    // 弹出: 下一拍清 valid; 其余字段保持 (等下次装填时整体覆盖)
                    item[i].valid <= 1'b0;
                end
                else begin
                    // 发起 Page Walk: page_walk_start 置 1, 只在重新装填时清
                    if (pw_issue && pw_buf_idx[i]) begin
                        item[i].page_walk_start <= 1'b1;
                    end

                    // Page Walk 结束: 发起条目的 page_walk_finish 置 1;
                    // 合法 PTE 清 page_walk_err, 非法 PTE 把错误位记下来
                    if (pwu_finish_valid && finish_idx[i]) begin
                        item[i].page_walk_finish <= 1'b1;
                        item[i].page_walk_err    <= pte_ok ? '0 : pwu_finish_item.err;
                    end

                    // 合法 PTE 命中: pte_hit 置 1 (发起条目自身也必然命中)
                    if (pte_ok && pte_match_vec[i]) begin
                        item[i].pte_hit <= 1'b1;
                    end

                    // 置无效 (刷新): 只标已存在的有效条目
                    if (inv_hit_vec[i]) begin
                        item[i].flushed <= 1'b1;
                    end
                end
            end
        end
    end

    // =====================================================================
    // 条目数据字段 (无复位, 只在装填 / PTE 命中时更新)
    // =====================================================================

    always_ff @(posedge clk) begin
        for (int i = 0; i < ITEM_DEPTH; i++) begin
            if (fill0 && fill0_pos[i]) begin
                item[i].req_pa               <= cam0_miss_item.pa[PA_MEM_WIDTH-1:0];
                item[i].req_id               <= cam0_miss_item.id;
                item[i].pte_hit_pa_base      <= '0;
                item[i].pte_hit_eid          <= '0;
                item[i].pte_hit_token_id     <= '0;
                item[i].pte_hit_token_value  <= '0;
                item[i].pte_hit_s_pfn        <= '0;
            end
            else if (fill1 && fill1_pos[i]) begin
                item[i].req_pa               <= cam1_miss_item.pa[PA_MEM_WIDTH-1:0];
                item[i].req_id               <= cam1_miss_item.id;
                item[i].pte_hit_pa_base      <= '0;
                item[i].pte_hit_eid          <= '0;
                item[i].pte_hit_token_id     <= '0;
                item[i].pte_hit_token_value  <= '0;
                item[i].pte_hit_s_pfn        <= '0;
            end
            else if (pte_ok && pte_match_vec[i] && !pte_hit_vec[i]) begin
                item[i].pte_hit_pa_base      <= pwu_finish_item.pa_base;
                item[i].pte_hit_eid          <= pwu_finish_item.eid;
                item[i].pte_hit_token_id     <= pwu_finish_item.token_id;
                item[i].pte_hit_token_value  <= pwu_finish_item.token_value;
                item[i].pte_hit_s_pfn        <= pwu_finish_item.s_pfn;
            end
        end
    end

    // =====================================================================
    // 占用计数 / 将满
    // =====================================================================

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            occupy_cnt <= '0;
        end
        else begin
            occupy_cnt <= occupy_cnt + CNT_WIDTH'(fill_num) - CNT_WIDTH'(pop_issue);
        end
    end

    assign almost_full = (occupy_cnt >= CNT_WIDTH'(ITEM_DEPTH - 1));

`ifdef ASSERT_ON
    // ---- 装填 ----
    `assert_clk(a_fill0_onehot0, ($onehot0(fill0_pos)))
    `assert_clk(a_fill1_onehot0, ($onehot0(fill1_pos)))
    `assert_clk(a_fill_distinct, ((fill0 && fill1) |-> (fill0_pos != fill1_pos)))
    `assert_clk(a_fill_on_free,  ((fill_vec & valid_vec) == '0))
    `assert_clk(a_fill_num_match, ($countones(fill_vec) == fill_num))
    `assert_clk(a_cam0_miss_fill, (cam0_miss_en |-> fill0))
    `assert_clk(a_cam1_miss_fill, (cam1_miss_en |-> fill1))
    `assert_clk(a_cam0_pa47_zero, (cam0_miss_en |-> !cam0_miss_item.pa[PA_WIDTH-1]))
    `assert_clk(a_cam1_pa47_zero, (cam1_miss_en |-> !cam1_miss_item.pa[PA_WIDTH-1]))

    // ---- 计数 / 将满 ----
    `assert_clk(a_occupy_cnt_match, (occupy_cnt == CNT_WIDTH'($countones(valid_vec))))
    `assert_clk(a_almost_full_match,
                (almost_full == (occupy_cnt >= CNT_WIDTH'(ITEM_DEPTH - 1))))

    // ---- 弹出 ----
    `assert_clk(a_pop_cand_busy0, ((pop_cand_vec & page_walk_busy_vec) == '0))
    `assert_clk(a_pop_oldest_onehot0, ($onehot0(pop_oldest_vec)))
    `assert_clk(a_pop_oldest_from_cand, ((pop_oldest_vec & ~pop_cand_eff) == '0))
    `assert_clk(a_pop_oldest_exists,
                ((|pop_cand_eff) |-> $onehot(pop_oldest_vec)))
    `assert_clk(a_pop_buf_idx_onehot, (pop_buf_valid |-> $onehot(pop_buf_idx)))
    `assert_clk(a_pop_buf_entry_valid,
                (pop_buf_valid |-> (|(pop_buf_idx & valid_vec))))
    `assert_x_value(a_pop_buf_item_x, pop_buf_valid, pop_buf_item)

    // ---- 发起 Page Walk ----
    `assert_clk(a_pw_cand_disjoint, ((pop_cand_vec & pw_cand_vec) == '0))
    `assert_clk(a_pw_oldest_onehot0, ($onehot0(pw_oldest_vec)))
    `assert_clk(a_pw_oldest_from_cand, ((pw_oldest_vec & ~pw_cand_eff) == '0))
    `assert_clk(a_pw_oldest_exists,
                ((|pw_cand_eff) |-> $onehot(pw_oldest_vec)))
    `assert_clk(a_pw_buf_idx_onehot, (pw_buf_valid |-> $onehot(pw_buf_idx)))
    `assert_clk(a_pw_buf_entry_valid,
                (pw_buf_valid |-> (|(pw_buf_idx & valid_vec))))
    `assert_x_value(a_pw_buf_item_x, pw_buf_valid, pw_buf_item)
    `assert_clk(a_pw_item_pa47_zero,
                (sdmq_pw_valid |-> !sdmq_pw_item.pa[PA_WIDTH-1]))

    // 弹出和 Page Walk 不能同时占住同一个条目
    `assert_clk(a_buf_not_same,
                (!(pop_buf_valid && pw_buf_valid &&
                   (|(pop_buf_idx & pw_buf_idx)))))
    `assert_clk(a_issue_not_same,
                (!(pop_issue && pw_issue && (|(pop_buf_idx & pw_buf_idx)))))

    // ---- Page Walk 结果 / 装填 ----
    `assert_clk(a_finish_idx_onehot, (pwu_finish_valid |-> $onehot(finish_idx)))
    `assert_clk(a_finish_entry_valid, (pwu_finish_valid |-> finish_entry_valid))
    `assert_clk(a_finish_entry_busy, (pwu_finish_valid |-> finish_entry_busy))
    `assert_clk(a_finish_entry_not_finished,
                (pwu_finish_valid |-> !finish_entry_finished))
    `assert_clk(a_finish_pa47_zero,
                (pwu_finish_valid |-> !pwu_finish_item.pa_base[PA_BASE_WIDTH-1]))
    `assert_clk(a_fill_cond_valid, (fill_valid |-> fill_cond))
    `assert_clk(a_fill_ready, (fill_valid |-> fill_ready))
    `assert_clk(a_fill_pa47_zero,
                (fill_valid |-> !fill_item.tag_item.pa_base[PA_BASE_WIDTH-1]))
    `assert_clk(a_fill_up_ge_base,
                (fill_valid |-> (fill_item.tag_item.pa_up >=
                                 fill_item.tag_item.pa_base[PA_UP_WIDTH-1:0])))

    // ---- 置无效 ----
    `assert_clk(a_inv_sel_pa47_zero,
                ((inv_en && inv_sel) |-> !inv_sel_pa[PA_BASE_WIDTH-1]))
    `assert_clk(a_inv_exclusive, (inv_en |-> !(inv_all && inv_sel)))
`endif

endmodule

`default_nettype wire
