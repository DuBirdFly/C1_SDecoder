`default_nettype none

module sdecoder_onehot0_mux #(
    parameter int unsigned N     = 128,     // 输入路数 (>= 1)
    parameter int unsigned WIDTH = 8        // 每路数据位宽 (>= 1)
) (
    input  logic [N-1:0]        sel,        // 选中 (one-hot, 允许全 0)
    input  logic [WIDTH-1:0]    din [N],    // N 路数据
    output logic [WIDTH-1:0]    dout        // 选中那一路; sel 全 0 时输出全 0
);

    // =========================================================================
    // 方案 1: 使用 always-for 的写法
    // 注: 如果 sel 不是 $onehot0, 则会输出 sel 最高有效位对应的 din
    // =========================================================================
    // always_comb begin
    //     dout = '0;
    //     for (int i = 0; i < N; i++) begin
    //         if (sel[i]) begin
    //             dout = din[i];
    //         end
    //     end
    // end

    // =========================================================================
    // 方案 2: 每个 din 都被对应位的 sel 选择, 如果被 sel 选中, 则为原值,
    //         如果未被 sel 选中, 则置为 0; 最后将所有被 sel 选过的 din_sel
    //         全都或在一起
    // 注: 这种方法如果 sel 不是 $onehot0, 则会导致 dout 行为异常, 需要在
    //     每个使用该模块的地方都加断言 (断言 sel 必须是 $onehot0)
    // =========================================================================

    logic [WIDTH-1:0] din_sel [N];

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < N; genvar_i++) begin : g_din_sel
            assign din_sel[genvar_i] = sel[genvar_i] ? din[genvar_i] : '0;
        end
    endgenerate

    always_comb begin
        dout = '0;
        for (int i = 0; i < N; i++) begin
            dout = dout | din_sel[i];
        end
    end

endmodule

`default_nettype wire
