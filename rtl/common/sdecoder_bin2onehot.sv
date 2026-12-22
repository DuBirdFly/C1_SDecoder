`default_nettype none

module sdecoder_bin2onehot #(
    parameter   BIN_WIDTH = 3,
    localparam  ONEHOT_WIDTH = 1 << BIN_WIDTH
) (
    input  logic [BIN_WIDTH-1:0]    bin,
    input  logic                    en,
    output logic [ONEHOT_WIDTH-1:0] onehot
);

    // =========================================================================
    // 方案 1: 使用 always-for 的写法
    // =========================================================================
    always_comb begin
        onehot = '0;
        if (en) begin
            onehot[bin] = 1'b1;
        end
    end

    // =========================================================================
    // 方案 2.1: 使用 << 的写法
    // =========================================================================
    // always_comb begin
    //     onehot = '0;
    //     if (en) begin
    //         onehot = ONEHOT_WIDTH'(1) << bin;
    //     end
    // end

    // =========================================================================
    // 方案 2.2: 使用 << 的写法
    // =========================================================================
    // always_comb begin
    //     onehot = '0;
    //     if (en) begin
    //         onehot = {{(ONEHOT_WIDTH-1){1'b0}}, 1'b1} << bin;
    //     end
    // end

endmodule

`default_nettype wire
