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
    // SDMQ 将满: 本拍申请装填后还剩 0 或 1 个空闲条目时拉高, 顶层据此同时反压两路 cam 请求
    // 注: SDMQ 的有效深度是 SDMQ_DEPTH - 1
    // =====================================================================
    output logic                                almost_full,

    // =====================================================================
    // 装填 SDTLB: 与 sdtlb 的 fill_* 握手
    // =====================================================================
    output logic                                fill_sdtlb_valid,
    input  logic                                fill_sdtlb_ready,
    output SDTLB_TAG_ITEM_t                     fill_sdtlb_tag_item,
    output SDTLB_DATA_ITEM_t                    fill_sdtlb_data_item,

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
    input  logic                                flush_en,
    input  logic                                flush_all,
    input  logic                                flush_sel,
    input  logic [PA_BASE_WIDTH-1:0]            flush_sel_pa
);

    // =====================================================================
    // 条目阵列与向量
    // =====================================================================
    SDMQ_ITEM_t            items            [SDMQ_DEPTH];
    logic [SDMQ_DEPTH-1:0] items_age_matrix [SDMQ_DEPTH];

    logic [SDMQ_DEPTH-1:0] pop_valid_vector;
    logic [SDMQ_DEPTH-1:0] pop_ready_vector;

    logic [SDMQ_DEPTH-1:0] pw_start_ready_vector;
    logic [SDMQ_DEPTH-1:0] pw_start_valid_vector;

    SDPWU_FINISH_t         pw_finish_mark_item;
    logic                  pw_finish_mark_en;

    // =====================================================================
    // 条目阵列
    // =====================================================================
    sdmq_items u_items (
        .clk                    (clk                    ),
        .rst_n                  (rst_n                  ),

        .cam0_apply_en          (cam0_miss_en          ),
        .cam0_apply_item        (cam0_miss_item         ),
        .cam1_apply_en          (cam1_miss_en          ),
        .cam1_apply_item        (cam1_miss_item         ),

        .pop_valid_vector       (pop_valid_vector       ),
        .pop_ready_vector       (pop_ready_vector       ),

        .pw_start_ready_vector  (pw_start_ready_vector  ),
        .pw_start_valid_vector  (pw_start_valid_vector  ),

        .pw_finish_mark_en      (pw_finish_mark_en      ),
        .pw_finish_mark_item    (pw_finish_mark_item    ),

        .flush_en               (flush_en               ),
        .flush_all              (flush_all              ),
        .flush_sel              (flush_sel              ),
        .flush_sel_pa           (flush_sel_pa           ),

        .items                  (items                  ),
        .items_age_matrix       (items_age_matrix       ),

        .almost_full            (almost_full            )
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
        .fill_sdtlb_tag_item    (fill_sdtlb_tag_item    ),
        .fill_sdtlb_data_item   (fill_sdtlb_data_item   )
    );

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // fill_sdtlb
    `assert_clk(a_fill_sdtlb_valid_hold, ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> fill_sdtlb_valid))
    `assert_clk(a_fill_sdtlb_item_stable, ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> $stable({fill_sdtlb_tag_item, fill_sdtlb_data_item})))

    // sdmq_pop
    `assert_clk(a_sdmq_pop_valid_hold, ((sdmq_pop_valid & !sdmq_pop_ready) |=> sdmq_pop_valid))
    `assert_clk(a_sdmq_pop_item_stable, ((sdmq_pop_valid & !sdmq_pop_ready) |=> $stable(sdmq_pop_item)))

    // pw_finish 从 SDPWU 进来: valid 拉高后到握手前不能撤销, 荷载保持不变
    `assert_clk(a_pw_finish_valid_hold,  ((pw_finish_valid & !pw_finish_ready) |=> pw_finish_valid))
    `assert_clk(a_pw_finish_item_stable, ((pw_finish_valid & !pw_finish_ready) |=> $stable(pw_finish_item)))

    // pw_start 的 valid 由 SDPWU_CTRL 发起: valid 拉高后到握手前不能撤销
    // 荷载 pw_start_item 由 SDMQ 在 ready 侧给出, 设计方案允许 ready 及其荷载中途变化,
    // 因此这里不写标准的 data 保持断言
    `assert_clk(a_pw_start_valid_hold, ((pw_start_valid & !pw_start_ready) |=> pw_start_valid))

    // 注: 申请方向 (找空闲条目 / 两路不重叠 / 计数) 的约束都在 sdmq_items 里兜,
    //     这里只留跨模块的性质

    // 同一条目不可能既 "可弹出" 又 "可发起 Page Walk"
    `assert_clk(a_pop_pw_exclusive, ((pop_valid_vector & pw_start_ready_vector) == '0))

    // 装填等待期间不会有未命中申请: 装填 valid 拉高后, 只要 SDTLB 当拍没给 ready (只可能是刷新
    // 把 ready 挡住), 下一拍就不会出 `camN_miss_en`. 这个检查逐拍接力, 一直覆盖到握手前一拍,
    // 等价于 "从 `valid & !ready` 的下一拍起, 直到装填握手完成之前都没有 `camN_miss_en`"
    //   - 刷新期间 SDTLB 拉低 `camN_req_ready`, 查表握手不生效, miss 自然来不了
    //   - 握手当拍不再触发检查 (那一拍 ready 已经是 1)
    `assert_clk(a_fill_wait_no_miss,
        ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> ((cam0_miss_en | cam1_miss_en) == 1'b0)))

`endif

endmodule

`default_nettype wire
