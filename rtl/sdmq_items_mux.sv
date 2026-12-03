`include "sdecoder_pkg.svh"
`default_nettype none

// 按 one-hot0 的 sel 从 SDMQ 条目数组里选出 1 个条目
// 注: SDMQ_ITEM_t 是 packed struct, 这里先摊平成位向量数组, 再喂给通用的 onehot0_mux
//     (sel 全 0 时输出全 0; sel 多位同时有效时下标大的胜出, 调用方应保证 one-hot0)
module sdmq_items_mux
import sdecoder_pkg::*;
(
    input  logic [SDMQ_DEPTH-1:0]       sel,
    input  SDMQ_ITEM_t                  items [SDMQ_DEPTH],
    output SDMQ_ITEM_t                  item
);

    logic [SDMQ_ITEM_WIDTH-1:0] item_data [SDMQ_DEPTH];

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < SDMQ_DEPTH; genvar_i++) begin : gen_item_data
            assign item_data[genvar_i] = items[genvar_i];
        end
    endgenerate

    onehot0_mux #(
        .N     (SDMQ_DEPTH     ),
        .WIDTH (SDMQ_ITEM_WIDTH)
    ) u_onehot0_mux (
        .sel  (sel      ),
        .din  (item_data),
        .dout (item     )
    );

endmodule

`default_nettype wire
