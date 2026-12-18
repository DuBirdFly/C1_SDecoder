`include "sdecoder_constants.svh"
`default_nettype none

// SDTLB 的装填目标指针 (见设计方案 "装填指针"):
//   1. 有空闲条目时, 指向最低位的空闲条目;
//   2. 没有空闲条目时, 指向轮转指针的当前位置, 并在本次装填后左移一格
//      (设计方案里的 "伪随机指针" 在早期开发阶段先用轮转 $onehot 指针代替).
//
// 空闲位置由 occupy_vector 当拍组合找首 0:
//   free_exists = ~&occupy_vector
//   fill_vector = free_exists ? sdecoder_lod_find_first_zero(occupy_vector) : shift_onehot
//   fill_en_vector = fill_en ? fill_vector : '0;
//
// 注: 计算空闲条目的 free_exists 使用 ~&occupy_vector 的性能可能比 |first_free_vector 更好
//     (在不考虑综合器优化的情况下). 因为 first_free_vector 是 occupy_vector 找首 0 的组合
//     逻辑的结果, first_free_vector 比 occupy_vector 多大概 8 层逻辑级数, 天然不利于时序收敛

module sdtlb_fill_pointer #(
    parameter TLB_ENTRY_NUMBER = 128   // >= 2 (拼接式轮转: N-2 >= 0)
) (
    input  logic                            clk,
    input  logic                            rst_n,

    // 占用状态: 1 表示该条目已被占用, 本拍不可选作装填目标
    // 该信号通常等于 "当前 TLB 条目的有效位" | "未完成的装填请求 (在途的装填请求)"
    input  logic [TLB_ENTRY_NUMBER-1:0]     occupy_vector,

    // 装填请求 (1 拍) 与合成后的 one-hot 写使能
    input  logic                            fill_en,
    output logic [TLB_ENTRY_NUMBER-1:0]     fill_en_vector
);

    // 轮转指针: 只在 "满表装填 (即必须淘汰一个 TLB Entry)" 时步进
    logic [TLB_ENTRY_NUMBER-1:0] shift_onehot;

    // 最低位的空闲条目 (占用位图为 0 的最低一位); 全满时 first_free_vector = 0
    logic [TLB_ENTRY_NUMBER-1:0] first_free_vector;

    // 本拍选中的目标 (组合 one-hot; 没有装填请求时它仍然指着某一条, 所以不能直接拿去当使能)
    logic [TLB_ENTRY_NUMBER-1:0] fill_vector;

    // 是否有空闲条目
    wire free_exists = ~&occupy_vector;

    sdecoder_lod_find_first_zero #(
        .A_WIDTH (TLB_ENTRY_NUMBER)
    ) u_find_first_zero (
        .a          (occupy_vector),
        .direction  (1'b0),               // LSB2MSB: 从低位往高位找
        .dec        (first_free_vector),
        .enc        ()
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            shift_onehot <= {{(TLB_ENTRY_NUMBER-1){1'b0}}, 1'b1};
        end
        else if (fill_en && !free_exists) begin
            shift_onehot <= {shift_onehot[TLB_ENTRY_NUMBER-2:0], shift_onehot[TLB_ENTRY_NUMBER-1]};
        end
    end

    // 空闲优先, 否则用轮转指针
    assign fill_vector = free_exists ? first_free_vector : shift_onehot;

    // 没有装填请求时全 0, 有请求时就是选中的那一条 (严格 one-hot)
    assign fill_en_vector = fill_en ? fill_vector : '0;

`ifdef ASSERT_ON
    // 装填目标必须是严格 one-hot (否则这次装填会漏填 / 多填条目)
    `assert_clk(a_fill_sel_onehot, (fill_en |-> $onehot(fill_en_vector)))

    // 有空闲条目时, 目标必须是空闲的
    `assert_clk(a_fill_sel_free, ((fill_en && free_exists) |-> !(fill_vector & occupy_vector)))
`endif

endmodule

`default_nettype wire
