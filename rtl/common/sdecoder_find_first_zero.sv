`default_nettype none

// 从指定方向找输入里的第一个 0
//
//   - a: 输入向量
//   - direction: 查找方向
//     - direction = 0: LSB2MSB (从低往高找)
//     - direction = 1: MSB2LSB (从高往低找)
//   - dec: 第一个 0 的 onehot 位置 (按原 bit 顺序)
//     - 注: a 全 1 时 dec = 0

module sdecoder_find_first_zero #(
    parameter int unsigned A_WIDTH = 8
) (
    input  logic [A_WIDTH-1:0]      a,
    input  logic                    direction,
    output logic [A_WIDTH-1:0]      dec
);

    // below_one[i]: a[i-1:0] 全为 1, 即 i 的更低位里没有 0
    logic [A_WIDTH-1:0] below_one;
    // above_one[i]: a[A_WIDTH-1:i+1] 全为 1, 即 i 的更高位里没有 0
    logic [A_WIDTH-1:0] above_one;

    assign below_one[0]         = 1'b1;
    assign above_one[A_WIDTH-1] = 1'b1;

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < A_WIDTH - 1; genvar_i++) begin : g_prefix
            assign below_one[genvar_i+1] = below_one[genvar_i] & a[genvar_i];
            assign above_one[genvar_i]   = above_one[genvar_i+1] & a[genvar_i+1];
        end
    endgenerate

    // direction = 0 取低位方向的第一个 0, direction = 1 取高位方向的第一个 0
    assign dec = direction ? (above_one & ~a) : (below_one & ~a);

endmodule

`default_nettype wire
