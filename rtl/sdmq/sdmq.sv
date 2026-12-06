`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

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
    output logic                                fill_sdtlb_valid,
    input  logic                                fill_sdtlb_ready,
    output SDTLB_FILL_ITEM_t                    fill_sdtlb_item,

    // =====================================================================
    // 弹出可响应的最老条目: 与 SLMD_CALC_SDMQ 握手
    // =====================================================================
    output logic                                sdmq_pop_valid,
    input  logic                                sdmq_pop_ready,
    output SDMQ_ITEM_t                          sdmq_pop_item,

    // =====================================================================
    // 发起 Page Walk: 与 SDPWU_CTRL 握手
    // =====================================================================
    input  logic                                pw_start_valid,
    output logic                                pw_start_ready,
    output SDPWU_START_t                        pw_start_item,

    // =====================================================================
    // Page Walk 结束: 与 SDPWU_TOP 握手
    // =====================================================================
    input  logic                                pw_finish_valid,
    output logic                                pw_finish_ready,
    input  SDPWU_FINISH_t                       pw_finish_item,

    // =====================================================================
    // 置无效 (刷新): 来自 SDIOR
    // =====================================================================
    input  logic                                inv_en,
    input  logic                                inv_all,
    input  logic                                inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]            inv_sel_pa
);

    localparam int unsigned CNT_WIDTH = $clog2(SDMQ_DEPTH + 1);

    // =====================================================================
    // 条目阵列与向量
    // =====================================================================
    SDMQ_ITEM_t            items            [SDMQ_DEPTH];
    logic [SDMQ_DEPTH-1:0] items_age_matrix [SDMQ_DEPTH];

    logic [SDMQ_DEPTH-1:0] items_valid_vector;

    logic [SDMQ_DEPTH-1:0] pop_valid_vector;
    logic [SDMQ_DEPTH-1:0] pop_ready_vector;

    logic [SDMQ_DEPTH-1:0] pw_start_ready_vector;
    logic [SDMQ_DEPTH-1:0] pw_start_valid_vector;

    SDPWU_FINISH_t         pw_finish_mark_item;
    logic                  pw_finish_mark_en;

    logic [SDMQ_DEPTH-1:0] cam0_free_vector;
    logic [SDMQ_DEPTH-1:0] cam1_free_vector;

    wire  [SDMQ_DEPTH-1:0] cam0_apply_en_vector = cam0_miss_en ? cam0_free_vector : '0;
    wire  [SDMQ_DEPTH-1:0] cam1_apply_en_vector = cam1_miss_en ? cam1_free_vector : '0;

    // =====================================================================
    // 条目阵列
    // =====================================================================
    sdmq_items u_items (
        .clk                    (clk                    ),
        .rst_n                  (rst_n                  ),

        .cam0_apply_en_vector   (cam0_apply_en_vector   ),
        .cam0_apply_item        (cam0_miss_item         ),
        .cam1_apply_en_vector   (cam1_apply_en_vector   ),
        .cam1_apply_item        (cam1_miss_item         ),

        .pop_valid_vector       (pop_valid_vector       ),
        .pop_ready_vector       (pop_ready_vector       ),

        .pw_start_ready_vector  (pw_start_ready_vector  ),
        .pw_start_valid_vector  (pw_start_valid_vector  ),

        .pw_finish_mark_en      (pw_finish_mark_en      ),
        .pw_finish_mark_item    (pw_finish_mark_item    ),

        .inv_en                 (inv_en                 ),
        .inv_all                (inv_all                ),
        .inv_sel                (inv_sel                ),
        .inv_sel_pa             (inv_sel_pa             ),

        .items                  (items                  ),
        .items_valid_vector     (items_valid_vector     )
    );

    // =====================================================================
    // 申请条目 (年龄矩阵)
    // 注: 两路各找一个空闲条目 (cam0 从低往高找, cam1 从高往低找)
    // =====================================================================
    find_first_zero #(
        .A_WIDTH (SDMQ_DEPTH)
    ) u_cam0_free (
        .a         (items_valid_vector      ),
        .direction (1'b0                    ),
        .dec       (cam0_free_vector        ),
        .enc       (                        )
    );

    find_first_zero #(
        .A_WIDTH (SDMQ_DEPTH)
    ) u_cam1_free (
        .a         (items_valid_vector      ),
        .direction (1'b1                    ),
        .dec       (cam1_free_vector        ),
        .enc       (                        )
    );

    age_matrix #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_age_matrix (
        .clk       (clk                     ),
        .req_pos_1 (cam0_apply_en_vector    ),
        .req_pos_2 (cam1_apply_en_vector    ),
        .matrix    (items_age_matrix        )
    );

    // =====================================================================
    // 弹出 SDMQ 条目 (按年龄)
    // =====================================================================
    sdmq_pop_ctrl u_pop_ctrl (
        .clk                    (clk              ),
        .rst_n                  (rst_n            ),

        .items                  (items            ),
        .items_age_matrix       (items_age_matrix ),

        .pop_valid_vector       (pop_valid_vector ),
        .pop_ready_vector       (pop_ready_vector ),

        .pop_item               (sdmq_pop_item    ),
        .pop_valid              (sdmq_pop_valid   ),
        .pop_ready              (sdmq_pop_ready   )
    );

    // =====================================================================
    // 发起 Page Walk (按年龄)
    // =====================================================================
    sdmq_pw_start_ctrl u_pw_start_ctrl (
        .clk                   (clk                   ),
        .rst_n                 (rst_n                 ),

        .items                 (items                 ),
        .items_age_matrix      (items_age_matrix      ),

        .pw_start_ready_vector (pw_start_ready_vector ),
        .pw_start_valid_vector (pw_start_valid_vector ),

        .pw_start_valid        (pw_start_valid        ),
        .pw_start_ready        (pw_start_ready        ),
        .pw_start_item         (pw_start_item         )
    );

    // =====================================================================
    // Page Walk 结束: 装填 SDTLB + 标记条目
    // =====================================================================
    sdmq_pw_finish_ctrl u_pw_finish_ctrl (
        .clk                    (clk                    ),
        .rst_n                  (rst_n                  ),

        .pw_finish_valid        (pw_finish_valid        ),
        .pw_finish_ready        (pw_finish_ready        ),
        .pw_finish_item         (pw_finish_item         ),

        .items                  (items                  ),

        .pw_finish_mark_item    (pw_finish_mark_item    ),
        .pw_finish_mark_en      (pw_finish_mark_en      ),

        .fill_sdtlb_valid       (fill_sdtlb_valid       ),
        .fill_sdtlb_ready       (fill_sdtlb_ready       ),
        .fill_sdtlb_item        (fill_sdtlb_item        )
    );

    // =====================================================================
    // 占用条目计数 (almost_full 判据)
    // =====================================================================
    logic [CNT_WIDTH-1:0] used_cnt;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            used_cnt <= '0;
        end
        else begin
            used_cnt <= used_cnt + cam0_miss_en + cam1_miss_en - (sdmq_pop_valid & sdmq_pop_ready);
        end
    end

    assign almost_full = (used_cnt >= (SDMQ_DEPTH - 1));

`ifdef ASSERT_ON
    // 注: 申请 / 弹出 / pw_start 向量的 one-hot0 以及两路申请不重叠,
    //     由 sdmq_items 在条目层统一兜底, 这里不再重复

    // 申请向量是从 items_valid_vector 里找 0 得到的, 这条兜住选择逻辑的连线
    `assert_clk(a_cam0_apply_from_free, ((cam0_apply_en_vector & items_valid_vector) == '0))
    `assert_clk(a_cam1_apply_from_free, ((cam1_apply_en_vector & items_valid_vector) == '0))

    // 接口假设: 上层用 almost_full 反压, 保证申请到达时还有空闲条目.
    // 违反时申请会被静默丢弃 (apply 向量为 0), 下面的计数断言发现不了, 只能靠这两条
    `assert_clk(a_cam0_miss_has_slot, (cam0_miss_en |-> (|cam0_apply_en_vector)))
    `assert_clk(a_cam1_miss_has_slot, (cam1_miss_en |-> (|cam1_apply_en_vector)))

    // 计数器与条目 valid 的统计值一致
    // 兜住: 两路写进同一格 (apply_num 加 2 而 valid 只加 1) / 弹出译码错 / 计数失步
    `assert_clk(a_used_cnt_match, (used_cnt == $countones(items_valid_vector)))

    // 同一条目不可能既 "可弹出" 又 "可发起 Page Walk"
    `assert_clk(a_pop_pw_exclusive, ((pop_valid_vector & pw_start_ready_vector) == '0))

    // 装填窗口: SDTLB 在装填的 T+0/T+1/T+2 禁止查表, 而查表的 miss 要 1 拍才到 SDMQ,
    // 所以装填握手之后的 T+1/T+2/T+3 拍不会再出现新的 miss 申请
    //   - T+0 允许: T-1 拍的查表结果正好这一拍到
    //   - T+4 起可能又有: T+3 拍恢复查表, 下一拍出 miss
    // 注: 这是对上游 (SDTLB 的装填窗口 + 顶层反压) 的接口假设, 破了只会少标一次
    //     pw_finish_hit, 多走一次 Page Walk, 是性能问题不是功能问题
    `assert_clk(a_fill_no_apply_after,
        ((fill_sdtlb_valid & fill_sdtlb_ready) |=>
            ((cam0_miss_en | cam1_miss_en) == 1'b0) ##1
            ((cam0_miss_en | cam1_miss_en) == 1'b0) ##1
            ((cam0_miss_en | cam1_miss_en) == 1'b0)))
`endif

endmodule

`default_nettype wire
