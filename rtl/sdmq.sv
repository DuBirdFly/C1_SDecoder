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
    // [WARN] 先不要实现 fill 装填, 因为还没想好装填的时机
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
    SDMQ_ITEM_t item [SDMQ_DEPTH];

    logic [SDMQ_DEPTH-1:0] item_valid_vector;

    logic [SDMQ_DEPTH-1:0] cam0_apply_en_vector;
    logic [SDMQ_DEPTH-1:0] cam1_apply_en_vector;

    logic [SDMQ_DEPTH-1:0] pop_valid_vector;
    logic [SDMQ_DEPTH-1:0] pop_ready_vector;

    logic [SDMQ_DEPTH-1:0] pw_start_ready_vector;
    logic [SDMQ_DEPTH-1:0] pw_start_valid_vector;
    logic [SDMQ_DEPTH-1:0] pw_finish_self_vector;

    // 装填 SDTLB: 时机未定, 暂不实现, 输出固定为 0 避免 X
    assign fill_valid = 1'b0;
    assign fill_item  = '0;

    // Page Walk 结束: 当前 SDMQ 总能接收
    // [TODO] 后续与弹出 / 装填冲突时再考虑反压
    assign pw_finish_ready = 1'b1;

    wire pw_finish_en = pw_finish_valid & pw_finish_ready;

    // 边带里的 start 向量原样回给发起条目; 没握手时不打给任何条目
    assign pw_finish_self_vector = pw_finish_en ? pw_finish_item.sdmq_start_vector : '0;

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

        .pw_finish_en           (pw_finish_en           ),
        .pw_finish_self_vector  (pw_finish_self_vector  ),
        .pw_finish_item         (pw_finish_item         ),

        .inv_en                 (inv_en                 ),
        .inv_all                (inv_all                ),
        .inv_sel                (inv_sel                ),
        .inv_sel_pa             (inv_sel_pa             ),

        .item                   (item                   ),
        .item_valid_vector      (item_valid_vector      )
    );

    // 按位视图, 给 onehot0_mux 用
    logic [SDMQ_ITEM_WIDTH-1:0] item_data    [SDMQ_DEPTH];
    logic [PA_WIDTH-1:0]        item_req_pa  [SDMQ_DEPTH];

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < SDMQ_DEPTH; genvar_i++) begin : gen_item_view
            assign item_data[genvar_i]   = item[genvar_i];
            assign item_req_pa[genvar_i] = item[genvar_i].req_pa;
        end
    endgenerate

    // =====================================================================
    // 装填: 两路各找一个空闲条目 (cam0 从低往高找, cam1 从高往低找)
    // 注: 两路同拍申请时, 条目号大的更年轻由 age_matrix 保证
    // =====================================================================
    logic [SDMQ_DEPTH-1:0] cam0_free_vector;
    logic [SDMQ_DEPTH-1:0] cam1_free_vector;

    // 找空位: valid = 0 的位置就是空闲条目 (find_first_zero 找输入里的第一个 0)
    find_first_zero #(
        .A_WIDTH (SDMQ_DEPTH)
    ) u_cam0_free (
        .a         (item_valid_vector),
        .direction (1'b0             ),
        .dec       (cam0_free_vector ),
        .enc       (                 )
    );

    find_first_zero #(
        .A_WIDTH (SDMQ_DEPTH)
    ) u_cam1_free (
        .a         (item_valid_vector),
        .direction (1'b1             ),
        .dec       (cam1_free_vector ),
        .enc       (                 )
    );

    assign cam0_apply_en_vector = cam0_miss_en ? cam0_free_vector : '0;
    assign cam1_apply_en_vector = cam1_miss_en ? cam1_free_vector : '0;

    // =====================================================================
    // 年龄矩阵
    // =====================================================================
    logic [SDMQ_DEPTH-1:0] matrix [SDMQ_DEPTH-1:0];

    age_matrix #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_age_matrix (
        .clk       (clk              ),
        .req_pos_1 (cam0_apply_en_vector),
        .req_pos_2 (cam1_apply_en_vector),
        .matrix    (matrix           )
    );

    // =====================================================================
    // 弹出: 候选 = 条目给出的 pop_valid, 按年龄选最老
    // =====================================================================
    logic [SDMQ_DEPTH-1:0] pop_oldest_vector;

    age_matrix_find_oldest #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_find_oldest_pop (
        .matrix     (matrix           ),
        .item_valid (pop_valid_vector ),
        .oldest_vec (pop_oldest_vector)
    );

    assign sdmq_pop_valid   = |pop_oldest_vector;
    assign pop_ready_vector = sdmq_pop_ready ? pop_oldest_vector : '0;

    logic [SDMQ_ITEM_WIDTH-1:0] pop_item_data;

    onehot0_mux #(
        .N     (SDMQ_DEPTH),
        .WIDTH (SDMQ_ITEM_WIDTH)
    ) u_pop_item_mux (
        .sel  (pop_oldest_vector),
        .din  (item_data        ),
        .dout (pop_item_data  )
    );

    assign sdmq_pop_item = pop_item_data;

    // =====================================================================
    // 发起 Page Walk: 候选 = 条目的 pw_start_ready, 按年龄选最老
    // 由 PWU 主动发起, 握手当拍组合选中并给该条目一拍 pw_start_valid
    // =====================================================================
    logic [SDMQ_DEPTH-1:0] pw_start_oldest_vector;

    age_matrix_find_oldest #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_find_oldest_pw (
        .matrix     (matrix                ),
        .item_valid (pw_start_ready_vector ),
        .oldest_vec (pw_start_oldest_vector)
    );

    assign pw_start_ready = |pw_start_oldest_vector;

    wire pw_start_handshake = pw_start_valid & pw_start_ready;

    assign pw_start_valid_vector = pw_start_handshake ? pw_start_oldest_vector : '0;

    logic [PA_WIDTH-1:0] pw_start_pa;

    onehot0_mux #(
        .N     (SDMQ_DEPTH),
        .WIDTH (PA_WIDTH  )
    ) u_pw_start_pa_mux (
        .sel  (pw_start_oldest_vector),
        .din  (item_req_pa           ),
        .dout (pw_start_pa           )
    );

    assign pw_start_item.pa                = pw_start_handshake ? pw_start_pa : '0;
    assign pw_start_item.sdmq_start_vector = pw_start_valid_vector;

    // =====================================================================
    // 占用条目计数 (almost_full 判据)
    // =====================================================================
    logic [CNT_WIDTH-1:0] used_cnt;

    wire [1:0] apply_num = {1'b0, (|cam0_apply_en_vector)}
                         + {1'b0, (|cam1_apply_en_vector)};

    wire pop_en_any = |pop_ready_vector;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            used_cnt <= '0;
        end
        else begin
            used_cnt <= used_cnt + apply_num - pop_en_any;
        end
    end

    // 还剩 0 或 1 个空闲条目 (即已用 >= SDMQ_DEPTH-1) 时拉高
    assign almost_full = (used_cnt >= (SDMQ_DEPTH - 1));

`ifdef ASSERT_ON
    // 注: 申请 / 弹出 / pw_start 向量的 one-hot0 以及两路申请不重叠,
    //     由 sdmq_items 在条目层统一兜底, 这里不再重复

    // 申请向量是从 item_valid_vector 里找 0 得到的, 这条兜住选择逻辑的连线
    `assert_clk(a_cam0_apply_from_free, ((cam0_apply_en_vector & item_valid_vector) == '0))
    `assert_clk(a_cam1_apply_from_free, ((cam1_apply_en_vector & item_valid_vector) == '0))

    // 接口假设: 上层用 almost_full 反压, 保证申请到达时还有空闲条目.
    // 违反时申请会被静默丢弃 (apply 向量为 0), 下面的计数断言发现不了, 只能靠这两条
    `assert_clk(a_cam0_miss_has_slot, (cam0_miss_en |-> (|cam0_apply_en_vector)))
    `assert_clk(a_cam1_miss_has_slot, (cam1_miss_en |-> (|cam1_apply_en_vector)))

    // 计数器与条目 valid 的统计值一致
    // 兜住: 两路写进同一格 (apply_num 加 2 而 valid 只加 1) / 弹出译码错 / 计数失步
    `assert_clk(a_used_cnt_match, (used_cnt == $countones(item_valid_vector)))

    // 按年龄选出的最老条目至多一个, 且弹出 / 发起互斥
    `assert_clk(a_pop_oldest_onehot, $onehot0(pop_oldest_vector))
    `assert_clk(a_pw_oldest_onehot, $onehot0(pw_start_oldest_vector))
    `assert_clk(a_pop_pw_exclusive, ((pop_oldest_vector & pw_start_oldest_vector) == '0))

    // Page Walk 返回的边带必须指向恰好一个条目, 否则结果无人认领、被静默丢弃
    `assert_clk(a_pw_finish_self_onehot, (pw_finish_en |-> $onehot(pw_finish_item.sdmq_start_vector)))

    // [TODO] fill 尚未实现, 等 fill 落地后再补它对条目分配的约束:
    //        fill 握手成功的 T+0 拍 (当拍) 允许 camN_miss_en 申请,
    //        T+1/2/3/4 拍断言不可能存在 camN_miss_en 的申请
`endif

endmodule

`default_nettype wire
