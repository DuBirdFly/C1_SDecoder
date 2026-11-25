`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdtlb_data
import sdecoder_pkg::*;
(
    // 装填写入: 已经门控好的 one-hot 写使能 (由 tlb_fill_pointer 的出口给出, 和数据同级)
    // 这里只写 Latch, 所以整拍使能再经 icg 收窄到下一拍的高电平半拍就够了
    input  logic [SDTLB_ENTRIES-1:0]            fill_en_vector,
    input  logic [EID_WIDTH-1:0]                fill_eid,
    input  logic [TOKEN_ID_WIDTH-1:0]           fill_token_id,
    input  logic [TOKEN_VALUE_WIDTH-1:0]        fill_token_value,
    input  logic [S_PFN_WIDTH-1:0]              fill_s_pfn,

    output SDTLB_DATA_ITEM_t                    data_item [SDTLB_ENTRIES]
);

    // icg 的 Q: 比 fill_en_vector 晚一拍, 只在高电平半拍有效
    logic [SDTLB_ENTRIES-1:0] fill_en_vector_icg;

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < SDTLB_ENTRIES; genvar_i++) begin : gen_data_item
            // 写窗口只有高电平半拍, 关断沿离下一笔数据跳变还有半个周期,
            // 背靠背装填也不会把下一笔的数据写进上一条 (见 doc/design_plan/Latch 易错点.md)
            icg u_icg (
                .CP             (clk                             ),
                .E              (fill_en_vector[genvar_i]        ),
                .Q              (fill_en_vector_icg[genvar_i]    )
            );

            sdtlb_data_item u_data_item (
                .fill_en       (fill_en_vector_icg[genvar_i]),
                .fill_eid      (fill_eid),
                .fill_token_id (fill_token_id),
                .fill_token_value (fill_token_value),
                .fill_s_pfn    (fill_s_pfn),

                .data_item     (data_item[genvar_i])
            );
        end
    endgenerate

endmodule

`default_nettype wire
