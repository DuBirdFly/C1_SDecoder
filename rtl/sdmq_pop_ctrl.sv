`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// 弹出控制: 按年龄选出最老的可弹出条目, 并寄存 1 个待弹出的条目.
//   - 从条目给的可弹出向量里按年龄选最老 (正在握手弹掉的那条排除, 这样握手当拍
//     就能选出下一个候选);
//   - 空的时候把选中的条目装进寄存器;
//   - pop_valid 拉起后, 除非 pop_valid & pop_ready 握手成功, 否则不会拉低;
//   - pop_valid 为 1 时 pop_item 和选中的条目都不变 (候选后面变得再老也不换);
//   - 握手当拍用 pop_ready_vector 通知条目阵列弹哪一条.
module sdmq_pop_ctrl
import sdecoder_pkg::*;
(
    input  logic                    clk,
    input  logic                    rst_n,

    // 年龄矩阵: matrix[i][j] = 1 表示 i 比 j 年轻
    input  logic [SDMQ_DEPTH-1:0]   matrix [SDMQ_DEPTH],

    // 条目给出的可弹出向量 (每条各自有效), 以及条目内容 (给 mux 用)
    input  SDMQ_ITEM_t              pop_items [SDMQ_DEPTH],
    input  logic [SDMQ_DEPTH-1:0]   pop_valid_vector,

    // 握手当拍告诉条目阵列弹哪一条 (one-hot0)
    output logic [SDMQ_DEPTH-1:0]   pop_ready_vector,

    output SDMQ_ITEM_t              pop_item,
    output logic                    pop_valid,
    input  logic                    pop_ready
);

    logic [SDMQ_DEPTH-1:0] pop_oldest_vector;
    logic [SDMQ_DEPTH-1:0] pop_sel_vector;

    SDMQ_ITEM_t            sel_item;

    wire pop_en = pop_valid & pop_ready;

    // 正在握手弹掉的那条要在候选里排除: 它的 valid 要到这一沿之后才清,
    // 不排除的话握手当拍会把同一条又选一次
    age_matrix_find_oldest #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_find_oldest_pop (
        .matrix     (matrix                              ),
        .item_valid (pop_valid_vector & ~pop_ready_vector),
        .oldest_vec (pop_oldest_vector                   )
    );

    sdmq_items_mux u_sel_mux (
        .sel   (pop_oldest_vector),
        .items (pop_items        ),
        .item  (sel_item         )
    );

    assign pop_ready_vector = pop_en ? pop_sel_vector : '0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pop_valid      <= 1'b0;
            pop_item       <= '0;
            pop_sel_vector <= '0;
        end
        else if (!pop_valid || pop_en) begin
            // 空, 或本拍握手完成: 直接装候选
            pop_valid      <= |pop_oldest_vector;
            pop_item       <= sel_item;
            pop_sel_vector <= pop_oldest_vector;
        end
    end

`ifdef ASSERT_ON
    // 按年龄选出的最老条目至多一个
    `assert_clk(a_pop_oldest_onehot, $onehot0(pop_oldest_vector))
`endif

endmodule

`default_nettype wire
