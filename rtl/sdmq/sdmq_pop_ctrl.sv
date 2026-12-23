`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// 弹出控制: 按年龄选出最老的可弹出条目, 并寄存 1 个待弹出的条目.
//   - 从条目给的可弹出向量里按年龄选最老;
//   - 状态机只有 2 个状态, 连续弹出时最快 2 拍处理 1 个条目弹出:
//       IDLE: pop_valid = 0, 把最老候选 sdmq 条目装进寄存器 (`pop_valid_vector` 为空就一直停在 IDLE)
//       POP : pop_valid = 1, 冻结荷载数据, 拉高 pop_valid (在握手前不会撤销), 等待 pop_ready 握手
//   - 握手 (pop_valid & pop_ready) 当拍只清空, 下一拍回 IDLE 重新装, 所以中间必空 1 拍
//   - 寄存条目是为了保证 "pop_valid 有效期间荷载不变": 候选会随 `page_walk_busy` / 新来的
//     申请变化 (候选后面变得再老也不换), 不寄存做不到
//   - 握手当拍用 pop_ready_vector 通知条目阵列弹哪一条

module sdmq_pop_ctrl
import sdecoder_pkg::*;
(
    input  logic                    clk,
    input  logic                    rst_n,

    input  SDMQ_ITEM_t              items               [SDMQ_DEPTH],
    input  logic [SDMQ_DEPTH-1:0]   items_age_matrix    [SDMQ_DEPTH],

    input  logic [SDMQ_DEPTH-1:0]   pop_valid_vector,
    output logic [SDMQ_DEPTH-1:0]   pop_ready_vector,

    output SDMQ_ITEM_t              pop_item,
    output logic                    pop_valid,
    input  logic                    pop_ready
);

    typedef enum logic {
        S_IDLE,                             // 没有待弹出的条目, 这拍装最老候选
        S_POP                               // 已寄存一条, 冻结荷载等 pop_ready 握手
    } State_e;

    State_e                state;

    logic [SDMQ_DEPTH-1:0] pop_oldest_vector;
    logic [SDMQ_DEPTH-1:0] pop_oldest_vector_r;
    SDMQ_ITEM_t            pop_oldest_item;

    wire pop_en = pop_valid & pop_ready;

    sdecoder_age_matrix_find_oldest #(
        .ITEM_DEPTH (SDMQ_DEPTH)
    ) u_find_oldest_pop (
        .matrix     (items_age_matrix  ),
        .item_valid (pop_valid_vector  ),
        .oldest_vec (pop_oldest_vector )
    );

    sdecoder_mux_onehot0 #(
        .N     (SDMQ_DEPTH     ),
        .WIDTH ($bits(SDMQ_ITEM_t))
    ) u_onehot0_mux (
        .sel  (pop_oldest_vector),
        .din  (items),
        .dout (pop_oldest_item)
    );

    assign pop_valid        = (state == S_POP);
    assign pop_ready_vector = pop_en ? pop_oldest_vector_r : '0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state               <= S_IDLE;
            pop_oldest_vector_r <= '0;
        end
        else begin
            case (state)
                S_IDLE: begin
                    if (|pop_valid_vector) begin
                        state               <= S_POP;
                        pop_oldest_vector_r <= pop_oldest_vector;
                    end
                end

                S_POP: begin
                    if (pop_en) begin
                        state <= S_IDLE;
                    end
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (state == S_IDLE) begin
            pop_item <= pop_oldest_item;
        end
    end

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // valid 拉高后不撤销; 握手当拍之后必空 1 拍 (吞吐 1 条 / 2 拍的来源)
    `assert_clk(a_pop_valid_hold,    ((pop_valid & !pop_ready) |=> pop_valid))
    `assert_clk(a_pop_clear_on_hs,   ((pop_valid & pop_ready) |=> !pop_valid))

    // valid 有效期间荷载不变
    `assert_clk(a_pop_item_stable,   ((pop_valid & !pop_ready) |=> $stable(pop_item)))

    // 只有握手当拍才通知条目阵列弹哪一条
    `assert_clk(a_pop_ready_vector_gated,
                ((|pop_ready_vector) |-> (pop_valid & pop_ready)))

    // =====================================================================
    // 候选选择
    // =====================================================================
    // 选出来的最老候选必须是严格 onehot0 (没有候选时全 0); 寄存的那份在 valid 期间必须恰好 one-hot
    `assert_clk(a_pop_oldest_onehot, $onehot0(pop_oldest_vector))
    `assert_clk(a_pop_reg_onehot,    (pop_valid |-> $onehot(pop_oldest_vector_r)))

    // 状态转移用请求侧的 `pop_valid_vector` 判 "有没有候选", 这里把两条等价关系钉住:
    // 有候选就一定能选出最老的一条 (年龄矩阵坏掉时这里会先报出来)
    `assert_clk(a_pop_found_when_valid, ((|pop_valid_vector) |-> (|pop_oldest_vector)))
`endif

endmodule

`default_nettype wire
