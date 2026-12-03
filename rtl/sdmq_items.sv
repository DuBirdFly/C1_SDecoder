`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SDMQ 的 16 个条目 (sdmq_item) 的封装.
//
// 这里只做"广播 + 向量收拢 + one-hot 分发"的连线, 不含任何策略:
//   - 申请写到哪两个条目、弹出选哪一条、发起 Page Walk 选哪一条, 都由顶层 sdmq.sv 决定;
//   - 本模块只负责把顶层的 one-hot 向量分发到各条目, 以及把各条目的输出收成向量.
module sdmq_items
import sdecoder_pkg::*;
(
    input  logic                        clk,
    input  logic                        rst_n,

    // 申请: 同拍最多 2 笔 (cam0 / cam1 的未命中), 向量由顶层给出 (各自 one-hot0)
    input  logic [SDMQ_DEPTH-1:0]       cam0_apply_en_vector,
    input  SDTLB_REQ_ITEM_t             cam0_apply_item,
    input  logic [SDMQ_DEPTH-1:0]       cam1_apply_en_vector,
    input  SDTLB_REQ_ITEM_t             cam1_apply_item,

    // 弹出: 顶层按年龄选出最老条目 (one-hot), 这里只做分发
    output logic [SDMQ_DEPTH-1:0]       pop_valid_vector,
    input  logic [SDMQ_DEPTH-1:0]       pop_ready_vector,

    // 发起 Page Walk: ready 是各条目的候选, valid 是顶层握手当拍打给选中条目的 one-hot
    output logic [SDMQ_DEPTH-1:0]       pw_start_ready_vector,
    input  logic [SDMQ_DEPTH-1:0]       pw_start_valid_vector,

    // Page Walk 返回: item 内容广播, self 由顶层按返回的条目号译码后给出
    input  logic                        pw_finish_en,
    input  SDPWU_FINISH_t               pw_finish_item,

    // 置无效: 广播给全部条目
    input  logic                        inv_en,
    input  logic                        inv_all,
    input  logic                        inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]    inv_sel_pa,

    // 各条目的内容 (给顶层的年龄矩阵 / 响应拼装用)
    output SDMQ_ITEM_t                  item [SDMQ_DEPTH],
    output logic [SDMQ_DEPTH-1:0]       item_valid_vector
);

    wire  [SDMQ_DEPTH-1:0] cam_apply_en_vector;
    logic [SDMQ_DEPTH-1:0] pw_finish_self_vector;

    assign cam_apply_en_vector = cam0_apply_en_vector | cam1_apply_en_vector;
    assign pw_finish_self_vector = pw_finish_item.sdmq_start_vector;

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < SDMQ_DEPTH; genvar_i++) begin : gen_item

            wire SDTLB_REQ_ITEM_t apply_item = cam0_apply_en_vector[genvar_i] ?
                                               cam0_apply_item : cam1_apply_item;

            sdmq_item u_item (
                .clk             (clk                              ),
                .rst_n           (rst_n                            ),

                .apply_en        (cam_apply_en_vector[genvar_i]    ),
                .apply_item      (apply_item                       ),

                .pop_valid       (pop_valid_vector[genvar_i]       ),
                .pop_ready       (pop_ready_vector[genvar_i]       ),

                .pw_start_ready  (pw_start_ready_vector[genvar_i]  ),
                .pw_start_valid  (pw_start_valid_vector[genvar_i]  ),

                .pw_finish_en    (pw_finish_en                     ),
                .pw_finish_self  (pw_finish_self_vector[genvar_i]  ),
                .pw_finish_item  (pw_finish_item                   ),

                .inv_en          (inv_en                           ),
                .inv_all         (inv_all                          ),
                .inv_sel         (inv_sel                          ),
                .inv_sel_pa      (inv_sel_pa                       ),

                .item            (item[genvar_i]                   )
            );

            assign item_valid_vector[genvar_i] = item[genvar_i].valid;
        end
    endgenerate

`ifdef ASSERT_ON
    // 顶层给本模块的 one-hot 约束, 在这里统一兜底
    `assert_clk(a_cam0_apply_onehot0, $onehot0(cam0_apply_en_vector))
    `assert_clk(a_cam1_apply_onehot0, $onehot0(cam1_apply_en_vector))
    `assert_clk(a_apply_no_overlap, ((cam0_apply_en_vector & cam1_apply_en_vector) == '0))
    `assert_clk(a_pop_ready_onehot0, $onehot0(pop_ready_vector))
    `assert_clk(a_pw_start_valid_onehot0, $onehot0(pw_start_valid_vector))

    // 返回握手当拍, start 向量必须恰好指向 1 个条目 (全 0 会让结果无人认领)
    `assert_clk(a_pw_finish_self_onehot, (pw_finish_en |-> $onehot(pw_finish_self_vector)))
`endif

endmodule

`default_nettype wire
