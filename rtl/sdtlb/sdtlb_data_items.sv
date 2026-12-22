`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdtlb_data_items
import sdecoder_pkg::*;
(
    input  logic                                clk,
    input  logic                                rst_n,

    input  logic [SDTLB_ITEM_NUM-1:0]           fill_en_vector,
    input  SDTLB_DATA_ITEM_t                    fill_data_item,

    output SDTLB_DATA_ITEM_t                    data_item [SDTLB_ITEM_NUM]
);

    // [TODO] 生成 1 个 sdecoder_icg 给所有 latch 用还是给每个 latch 都配一个 sdecoder_icg?
    logic [SDTLB_ITEM_NUM-1:0]      fill_en_vector_icg;
    SDTLB_DATA_ITEM_t               fill_data_item_r;

    always_ff @(posedge clk) begin
        fill_data_item_r <= fill_data_item;
    end

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < SDTLB_ITEM_NUM; genvar_i++) begin : gen_data_item
            sdecoder_icg u_icg (
                .CP                 (clk),
                .E                  (fill_en_vector[genvar_i]),
                .Q                  (fill_en_vector_icg[genvar_i])
            );

            sdtlb_data_item u_data_item (
                .fill_en_icg        (fill_en_vector_icg[genvar_i]),
                .fill_data_item     (fill_data_item_r),
                .data_item          (data_item[genvar_i])
            );
        end
    endgenerate

endmodule

`default_nettype wire
