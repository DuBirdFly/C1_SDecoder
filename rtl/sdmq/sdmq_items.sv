`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdmq_items
import sdecoder_pkg::*;
(
    input  logic                        clk,
    input  logic                        rst_n,

    // 申请: 同拍最多 2 笔申请, 由本模块找空闲条目决定落点
    input  logic                        cam0_apply_en,
    input  SDTLB_REQ_ITEM_t             cam0_apply_item,
    input  logic                        cam1_apply_en,
    input  SDTLB_REQ_ITEM_t             cam1_apply_item,

    // 弹出
    output logic [SDMQ_DEPTH-1:0]       pop_valid_vector,
    input  logic [SDMQ_DEPTH-1:0]       pop_ready_vector,

    // 发起 Page Walk
    output logic [SDMQ_DEPTH-1:0]       pw_start_ready_vector,
    input  logic [SDMQ_DEPTH-1:0]       pw_start_valid_vector,

    // Page Walk 返回
    input  logic                        pw_finish_mark_en,
    input  SDPWU_FINISH_t               pw_finish_mark_item,

    // 置无效
    input  logic                        flush_en,
    input  logic                        flush_all,
    input  logic                        flush_sel,
    input  logic [PA_BASE_WIDTH-1:0]    flush_sel_pa,

    // 条目的内容
    output SDMQ_ITEM_t                  items [SDMQ_DEPTH],
    output logic [SDMQ_DEPTH-1:0]       items_age_matrix [SDMQ_DEPTH],

    // 将满: 本拍申请装填后还剩 0 或 1 个空闲条目 (有效深度 SDMQ_DEPTH-1),
    //       顶层据此反压两路 cam 请求
    output logic                        almost_full
);

    localparam CNT_WIDTH = $clog2(SDMQ_DEPTH + 1);

    logic [SDMQ_DEPTH-1:0] items_valid_vector;

    logic [SDMQ_DEPTH-1:0] cam0_free_vector;
    logic [SDMQ_DEPTH-1:0] cam1_free_vector;

    logic [SDMQ_DEPTH-1:0] cam0_apply_en_vector;
    logic [SDMQ_DEPTH-1:0] cam1_apply_en_vector;

    logic                  cam0_flush_match;
    logic                  cam1_flush_match;

    logic                  cam0_pw_finish_match;
    logic                  cam1_pw_finish_match;

    wire                   cam0_pw_finish_match_high_equal;
    wire                   cam0_pw_finish_match_low_range;
    wire                   cam1_pw_finish_match_high_equal;
    wire                   cam1_pw_finish_match_low_range;

    logic [SDMQ_DEPTH-1:0] cam0_apply_flushed_vector;
    logic [SDMQ_DEPTH-1:0] cam1_apply_flushed_vector;

    logic [SDMQ_DEPTH-1:0] cam0_apply_pte_hit_vector;
    logic [SDMQ_DEPTH-1:0] cam1_apply_pte_hit_vector;

    wire  [SDMQ_DEPTH-1:0] cam_apply_en_vector;
    wire  [SDMQ_DEPTH-1:0] cam_apply_flushed_vector;
    wire  [SDMQ_DEPTH-1:0] cam_apply_pte_hit_vector;

    // =====================================================================
    // apply 条目
    // =====================================================================
    assign cam0_apply_en_vector = cam0_apply_en ? cam0_free_vector : '0;
    assign cam1_apply_en_vector = cam1_apply_en ? cam1_free_vector : '0;
    assign cam_apply_en_vector  = cam0_apply_en_vector | cam1_apply_en_vector;

    // =====================================================================
    // 判断当拍 flush_en 是否恰好刷新在途 apply
    // =====================================================================
    sdecoder_pa_match_high_equal u_cam0_flush_match_apply (
        .pa_base        (flush_sel_pa           ),
        .pa             (cam0_apply_item.pa     ),
        .match          (cam0_flush_match       )
    );

    sdecoder_pa_match_high_equal u_cam1_flush_match_apply (
        .pa_base        (flush_sel_pa           ),
        .pa             (cam1_apply_item.pa     ),
        .match          (cam1_flush_match       )
    );

    always_comb begin
        if (flush_en & (flush_all | (flush_sel & cam0_flush_match)))
            cam0_apply_flushed_vector = cam0_apply_en_vector;
        else
            cam0_apply_flushed_vector = '0;
    end

    always_comb begin
        if (flush_en & (flush_all | (flush_sel & cam1_flush_match)))
            cam1_apply_flushed_vector = cam1_apply_en_vector;
        else
            cam1_apply_flushed_vector = '0;
    end

    assign cam_apply_flushed_vector  = cam0_apply_flushed_vector | cam1_apply_flushed_vector;

    // =====================================================================
    // 判断当拍 pw_finish_mark_en 是否恰好命中在途 apply
    // =====================================================================
    sdecoder_pa_match_high_equal u_cam0_pw_finish_match_high_equal_apply (
        .pa_base        (pw_finish_mark_item.tag_item.pa_base           ),
        .pa             (cam0_apply_item.pa                             ),
        .match          (cam0_pw_finish_match_high_equal                   )
    );

    sdecoder_pa_match_low_range u_cam0_pw_finish_match_low_range_apply (
        .pa_base        (pw_finish_mark_item.tag_item.pa_base           ),
        .pa_up          (pw_finish_mark_item.tag_item.pa_up             ),
        .pa             (cam0_apply_item.pa                             ),
        .match          (cam0_pw_finish_match_low_range                 )
    );

    assign cam0_pw_finish_match = cam0_pw_finish_match_high_equal & cam0_pw_finish_match_low_range;

    sdecoder_pa_match_high_equal u_cam1_pw_finish_match_high_equal_apply (
        .pa_base        (pw_finish_mark_item.tag_item.pa_base           ),
        .pa             (cam1_apply_item.pa                             ),
        .match          (cam1_pw_finish_match_high_equal                   )
    );

    sdecoder_pa_match_low_range u_cam1_pw_finish_match_low_range_apply (
        .pa_base        (pw_finish_mark_item.tag_item.pa_base           ),
        .pa_up          (pw_finish_mark_item.tag_item.pa_up             ),
        .pa             (cam1_apply_item.pa                             ),
        .match          (cam1_pw_finish_match_low_range                 )
    );

    assign cam1_pw_finish_match = cam1_pw_finish_match_high_equal & cam1_pw_finish_match_low_range;

    always_comb begin
        if (pw_finish_mark_en & (pw_finish_mark_item.err == '0) & cam0_pw_finish_match)
            cam0_apply_pte_hit_vector = cam0_apply_en_vector;
        else
            cam0_apply_pte_hit_vector = '0;
    end

    always_comb begin
        if (pw_finish_mark_en & (pw_finish_mark_item.err == '0) & cam1_pw_finish_match)
            cam1_apply_pte_hit_vector = cam1_apply_en_vector;
        else
            cam1_apply_pte_hit_vector = '0;
    end

    assign cam_apply_pte_hit_vector  = cam0_apply_pte_hit_vector |
                                             cam1_apply_pte_hit_vector;

    // =====================================================================
    // 找空闲条目: cam0 从低往高找, cam1 从高往低找
    // =====================================================================
    sdecoder_find_first_zero #(
        .A_WIDTH (SDMQ_DEPTH)
    ) u_cam0_find_free (
        .a         (items_valid_vector      ),
        .direction (1'b0                    ),
        .dec       (cam0_free_vector        )
    );

    sdecoder_find_first_zero #(
        .A_WIDTH (SDMQ_DEPTH)
    ) u_cam1_find_free (
        .a         (items_valid_vector      ),
        .direction (1'b1                    ),
        .dec       (cam1_free_vector        )
    );

    // =====================================================================
    // 年龄矩阵
    // =====================================================================
    sdecoder_age_matrix #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_age_matrix (
        .clk       (clk                     ),
        .req_pos_1 (cam0_apply_en_vector    ),
        .req_pos_2 (cam1_apply_en_vector    ),
        .matrix    (items_age_matrix        )
    );

    // =====================================================================
    // 占用条目计数 ([TODO] 可能用 4 级加法器会更好? 但可能导致反压的时序变差)
    // =====================================================================
    logic [CNT_WIDTH-1:0] used_cnt;
    wire  [CNT_WIDTH-1:0] apply_cnt;
    wire  [CNT_WIDTH-1:0] used_cnt_after_apply;

    assign apply_cnt             = (|cam0_apply_en_vector) + (|cam1_apply_en_vector);
    assign used_cnt_after_apply = used_cnt + apply_cnt;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            used_cnt <= '0;
        end
        else begin
            used_cnt <= used_cnt + (|cam0_apply_en_vector) + (|cam1_apply_en_vector) -
                        (|pop_ready_vector);
        end
    end

    // 包含本拍正在装填的申请, 避免顶层在申请落地的这一拍仍看到旧的 used_cnt
    assign almost_full = (used_cnt_after_apply >= (SDMQ_DEPTH - 1));

    // =====================================================================
    // 例化 SDMQ 条目
    // =====================================================================
    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < SDMQ_DEPTH; genvar_i++) begin : gen_item

            wire SDTLB_REQ_ITEM_t apply_item = cam0_apply_en_vector[genvar_i] ?
                                               cam0_apply_item : cam1_apply_item;

            sdmq_item u_item (
                .clk                  (clk                                              ),
                .rst_n                (rst_n                                            ),

                .apply_en             (cam_apply_en_vector[genvar_i]                    ),
                .apply_flushed        (cam_apply_flushed_vector[genvar_i]               ),
                .apply_pte_hit  (cam_apply_pte_hit_vector[genvar_i]         ),
                .apply_item           (apply_item                                       ),

                .pop_valid            (pop_valid_vector[genvar_i]                       ),
                .pop_ready            (pop_ready_vector[genvar_i]                       ),

                .pw_start_ready       (pw_start_ready_vector[genvar_i]                  ),
                .pw_start_valid       (pw_start_valid_vector[genvar_i]                  ),

                .pw_finish_mark_en    (pw_finish_mark_en                                ),
                .pw_finish_mark_self  (pw_finish_mark_item.sdpwu_start_item.sdmq_start_vector[genvar_i]),
                .pw_finish_mark_item  (pw_finish_mark_item                              ),

                .flush_en             (flush_en                                         ),
                .flush_all            (flush_all                                        ),
                .flush_sel            (flush_sel                                        ),
                .flush_sel_pa         (flush_sel_pa                                     ),

                .item                 (items[genvar_i]                                  )
            );

            assign items_valid_vector[genvar_i] = items[genvar_i].valid;
        end
    endgenerate

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // 注: 本模块的 pop_valid_vector / pop_ready_vector 与
    //     pw_start_valid_vector / pw_start_ready_vector 是条目级的候选/授权向量;
    //     逐条目的 valid 保持断言在 sdmq_item, 带荷载的握手在外层模块

    // 申请向量的 one-hot0 与两路不重叠
    `assert_clk(a_cam0_apply_onehot0, $onehot0(cam0_apply_en_vector))
    `assert_clk(a_cam1_apply_onehot0, $onehot0(cam1_apply_en_vector))
    `assert_clk(a_apply_no_overlap, ((cam0_apply_en_vector & cam1_apply_en_vector) == '0))

    // 申请向量是从 items_valid_vector 里找 0 得到的
    `assert_clk(a_cam0_apply_from_free, ((cam0_apply_en_vector & items_valid_vector) == '0))
    `assert_clk(a_cam1_apply_from_free, ((cam1_apply_en_vector & items_valid_vector) == '0))

    // 接口假设: 上层用 almost_full 反压, 违反时申请会被静默丢弃 (下面两条兜底)
    `assert_clk(a_cam0_apply_has_slot, (cam0_apply_en |-> (|cam0_apply_en_vector)))
    `assert_clk(a_cam1_apply_has_slot, (cam1_apply_en |-> (|cam1_apply_en_vector)))

    // 计数器与条目 valid 的统计值一致
    // 兜住: 两路写进同一格 (计数加 2 而 valid 只加 1) / 弹出译码错 / 计数失步
    `assert_clk(a_used_cnt_match, (used_cnt == $countones(items_valid_vector)))

    // 将满时确实只剩 0 或 1 个空闲条目
    `assert_clk(a_almost_full_slots,
                (almost_full |-> ($countones(~items_valid_vector) <= (1 + apply_cnt))))

    `assert_clk(a_pop_ready_onehot0, $onehot0(pop_ready_vector))
    `assert_clk(a_pw_start_valid_onehot0, $onehot0(pw_start_valid_vector))

    // 返回握手当拍, start 向量必须恰好指向 1 个条目 (全 0 会让结果无人认领)
    `assert_clk(a_pw_finish_mark_self_onehot,
                (pw_finish_mark_en |-> $onehot(pw_finish_mark_item.sdpwu_start_item.sdmq_start_vector)))

    // 刷新命中的申请最多 1 笔 (与 camN_apply_en_vector 的 onehot0 一致)
    `assert_clk(a_cam0_apply_flushed_onehot0, $onehot0(cam0_apply_flushed_vector))
    `assert_clk(a_cam1_apply_flushed_onehot0, $onehot0(cam1_apply_flushed_vector))

    // 当拍 PTE 命中在途申请的最多 1 笔 (与 camN_apply_en_vector 的 onehot0 一致)
    `assert_clk(a_cam0_apply_pte_hit_onehot0, $onehot0(cam0_apply_pte_hit_vector))
    `assert_clk(a_cam1_apply_pte_hit_onehot0, $onehot0(cam1_apply_pte_hit_vector))
`endif

endmodule

`default_nettype wire
