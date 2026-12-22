`include "sdecoder_constants.svh"

`default_nettype none

// 轮转仲裁器 (Round Robin Arbiter)
//
// 仲裁口径 (行为描述):
//   - 从"上次授权路的下一位"开始循环扫描 req, 第一个为 1 的那一路是本次授权目标,
//     grant 是它的 one-hot; 复位后从 0 路开始
//   - en = 0 时不授权 (grant 全 0), 轮转状态保持
//   - req 全 0 时 grant 全 0, 轮转状态保持
//
// 实现: 用 mask 记录"上次授权路之后、本轮还没轮到"的高位, 不做变量索引
//   mask[i] = 1 <=> 第 i 路排在本次轮转的上次授权路之后
//   优先在 req & mask 里取最低位 1; mask 里没有请求说明已经扫到最高位,
//   回绕到整条 req 的最低位 1; 授权后 mask <= ~((grant << 1) - 1),
//   把被授权路及其低位屏蔽掉, 下一拍自然从下一位开始
module sdecoder_rr_arb #(
    parameter int unsigned N = 4        // 请求路数 (>= 1)
)(
    input  logic            clk,
    input  logic            rst_n,
    input  logic            en,         // 授权使能: 0 时不授权且轮转状态保持
    input  logic [N-1:0]    req,        // 各路的请求, 可以多路同时有效
    output logic [N-1:0]    grant       // 本拍授权 (至多 one-hot; en = 0 或 req 全 0 时全 0)
);

    // 轮转 mask: 复位全 1 (从 0 路开始), 只有授权成功时更新
    logic [N-1:0]   mask;

    logic [N-1:0]   req_masked;         // mask 范围内的请求
    logic [N-1:0]   grant_hi;           // mask 内最低位的请求
    logic [N-1:0]   grant_lo;           // 整条 req 最低位的请求 (回绕用)
    logic [N-1:0]   grant_sel;

    assign req_masked = req & mask;

    // 最低位 1 的隔离: x & -x, 就是一个优先级编码器
    assign grant_hi = req_masked & (~req_masked + 1'b1);
    assign grant_lo = req & (~req + 1'b1);

    // 先给上次授权路之后的 (高位), 高位没有请求再回绕到最低位
    assign grant_sel = (|req_masked) ? grant_hi : grant_lo;

    assign grant = en ? grant_sel : '0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mask <= {N{1'b1}};
        end
        else if (|grant) begin
            mask <= ~((grant << 1) - 1'b1);
        end
    end

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // 授权至多 1 路, 且只能落在有请求的那一路上
    `assert_clk(a_grant_onehot0, ($onehot0(grant)))
    `assert_clk(a_grant_from_req, ((grant & ~req) == '0))
`endif

endmodule

`default_nettype wire
