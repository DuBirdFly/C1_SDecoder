`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdtlb_data_item
import sdecoder_pkg::*;
(
    // 装填写入
    input  logic                            fill_en,
    input  logic [EID_WIDTH-1:0]            fill_eid,
    input  logic [HANDLE_ID_WIDTH-1:0]      fill_handle_id,
    input  logic [HANDLE_VALUE_WIDTH-1:0]   fill_handle_value,
    input  logic [S_PFN_WIDTH-1:0]          fill_s_pfn,

    // 条目内容输出
    output SDTLB_DATA_ITEM_t                data_item
);

    always_latch begin
        if (fill_en) begin
            data_item.eid          <= fill_eid;
            data_item.handle_id    <= fill_handle_id;
            data_item.handle_value <= fill_handle_value;
            data_item.s_pfn        <= fill_s_pfn;
        end
    end

endmodule

`default_nettype wire
