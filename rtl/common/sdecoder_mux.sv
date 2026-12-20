`default_nettype none

// 二进制索引多路选择器: 输入 N 路数据, 按 sel 选择一路输出
// 注: N 需为 2 的幂; sel 超出有效范围时输出全 0

module sdecoder_mux #(
    parameter int unsigned N         = 8,
    parameter int unsigned WIDTH     = 8,
    localparam int unsigned SEL_WIDTH = (N <= 1) ? 1 : $clog2(N)
) (
    input  logic [SEL_WIDTH-1:0]    sel,
    input  logic [WIDTH-1:0]        din [N],
    output logic [WIDTH-1:0]        dout
);

    localparam int unsigned ONEHOT_WIDTH = 1 << SEL_WIDTH;

    logic [ONEHOT_WIDTH-1:0] sel_onehot;

    sdecoder_bin2onehot #(
        .BIN_WIDTH (SEL_WIDTH)
    ) u_bin2onehot (
        .bin    (sel      ),
        .en     (1'b1     ),
        .onehot (sel_onehot)
    );

    sdecoder_mux_onehot0 #(
        .N     (N    ),
        .WIDTH (WIDTH)
    ) u_mux_onehot0 (
        .sel  (sel_onehot[N-1:0]),
        .din  (din              ),
        .dout (dout             )
    );

endmodule

`default_nettype wire
