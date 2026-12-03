`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// 弹出控制: 按年龄选出最老的可弹出条目, 并寄存 1 个待弹出的条目.
//   - 从条目给的可弹出向量里按年龄选最老 (正在握手弹掉的那条排除, 这样握手当拍
//     就能选出下一个候选);
//   - 空的时候把选中的条目装进寄存器;
//   - pop_valid 为 0 时表示内部寄存器无效
//   - pop_valid 拉起后, 除非 pop_valid & pop_ready 握手成功, 否则不会拉低;
//   - pop_valid 为 1 时 pop_item 和选中的条目都不变 (候选后面变得再老也不换);
//   - 握手当拍用 pop_ready_vector 通知条目阵列弹哪一条.
module sdmq_pop_ctrl
import sdecoder_pkg::*;
(
    input  logic                    clk,
    input  logic                    rst_n,

    input  logic [SDMQ_DEPTH-1:0]   matrix [SDMQ_DEPTH],

    input  SDMQ_ITEM_t              pop_items [SDMQ_DEPTH],
    input  logic [SDMQ_DEPTH-1:0]   pop_valid_vector,
    output logic [SDMQ_DEPTH-1:0]   pop_ready_vector,

    output SDMQ_ITEM_t              pop_item,
    output logic                    pop_valid,
    input  logic                    pop_ready
);

    logic [SDMQ_DEPTH-1:0] pop_oldest_vector;
    logic [SDMQ_DEPTH-1:0] pop_oldest_vector_r;

    SDMQ_ITEM_t            pop_oldest_item;

    wire pop_en      = pop_valid & pop_ready;

    // 本拍要把候选装进寄存器: 内部寄存器无效, 或本拍握手把旧的弹掉了
    wire pop_load_en = !pop_valid || pop_en;

    age_matrix_find_oldest #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_find_oldest_pop (
        .matrix     (matrix                              ),
        .item_valid (pop_valid_vector & ~pop_ready_vector),     // 正在握手弹掉的那条条目要在候选里排除
        .oldest_vec (pop_oldest_vector                   )
    );

    sdmq_items_mux u_sel_mux (
        .sel   (pop_oldest_vector),
        .items (pop_items        ),
        .item  (pop_oldest_item  )
    );

    assign pop_ready_vector = pop_en ? pop_oldest_vector_r : '0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pop_valid           <= 1'b0;
            pop_oldest_vector_r <= '0;
        end
        else if (pop_load_en) begin
            pop_valid           <= |pop_oldest_vector;
            pop_oldest_vector_r <= pop_oldest_vector;
        end
    end

    // 数据通路寄存器: 不带复位 (pop_valid 为 0 时没人看 pop_item)
    always_ff @(posedge clk) begin
        if (pop_load_en) begin
            pop_item <= pop_oldest_item;
        end
    end

`ifdef ASSERT_ON
    // 按年龄选出的最老条目至多一个
    `assert_clk(a_pop_oldest_onehot, $onehot0(pop_oldest_vector))
`endif

endmodule

`default_nettype wire
