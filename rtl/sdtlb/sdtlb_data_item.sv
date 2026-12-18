`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdtlb_data_item
import sdecoder_pkg::*;
(
    // 装填写入
    input  logic                            fill_en_icg,
    input  SDTLB_DATA_ITEM_t                fill_data_item,

    // 条目内容输出
    output SDTLB_DATA_ITEM_t                data_item
);

    always_latch begin
        if (fill_en_icg) begin
            data_item <= fill_data_item;
        end
    end

endmodule

`default_nettype wire
