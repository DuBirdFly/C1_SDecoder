`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdtlb_data
import sdecoder_pkg::*;
(
    input  logic                                clk,
    input  logic                                rst_n,

    input  logic [SDTLB_ITEM_NUM-1:0]           fill_en_vector,
    input  logic [EID_WIDTH-1:0]                fill_eid,
    input  logic [HANDLE_ID_WIDTH-1:0]          fill_handle_id,
    input  logic [HANDLE_VALUE_WIDTH-1:0]       fill_handle_value,
    input  logic [S_PFN_WIDTH-1:0]              fill_s_pfn,

    output SDTLB_DATA_ITEM_t                    data_item [SDTLB_ITEM_NUM]
);

    logic [SDTLB_ITEM_NUM-1:0]      fill_en_vector_icg;

    logic [EID_WIDTH-1:0]           fill_eid_r;
    logic [HANDLE_ID_WIDTH-1:0]     fill_handle_id_r;
    logic [HANDLE_VALUE_WIDTH-1:0]  fill_handle_value_r;
    logic [S_PFN_WIDTH-1:0]         fill_s_pfn_r;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_eid_r          <= '0;
            fill_handle_id_r    <= '0;
            fill_handle_value_r <= '0;
            fill_s_pfn_r        <= '0;
        end
        else begin
            fill_eid_r          <= fill_eid;
            fill_handle_id_r    <= fill_handle_id;
            fill_handle_value_r <= fill_handle_value;
            fill_s_pfn_r        <= fill_s_pfn;
        end
    end

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < SDTLB_ITEM_NUM; genvar_i++) begin : gen_data_item
            icg u_icg (
                .CP                 (clk),
                .E                  (fill_en_vector[genvar_i]),
                .Q                  (fill_en_vector_icg[genvar_i])
            );

            sdtlb_data_item u_data_item (
                .fill_en           (fill_en_vector_icg[genvar_i]),
                .fill_eid          (fill_eid_r                  ),
                .fill_handle_id    (fill_handle_id_r            ),
                .fill_handle_value (fill_handle_value_r         ),
                .fill_s_pfn        (fill_s_pfn_r                ),

                .data_item          (data_item[genvar_i])
            );
        end
    endgenerate

endmodule

`default_nettype wire
