`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// CAM 命中响应的 SLMD 计算 (单通道)
//   先纯组合逻辑实现, 时序能收下来最好, 不行这里加 1 拍
//   注: req_data_item 是 mux comb 直出的, 大概率时序收不下来

module slmd_calc
import sdecoder_pkg::*;
(
    input  logic                                clk,
    input  logic                                rst_n,

    input  logic                                req_en,
    input  SDTLB_REQ_ITEM_t                     req_item,
    input  SDTLB_TAG_ITEM_t                     req_tag_item,
    input  SDTLB_DATA_ITEM_t                    req_data_item,
    input  logic                                req_flushed,
    input  logic [SDMQ_RSP_ERR_WIDTH-1:0]       req_pw_err,

    output logic                                rsp_en,
    output logic [REQ_ID_WIDTH-1:0]             rsp_id,
    output logic [EID_WIDTH-1:0]                rsp_eid,
    output logic [HANDLE_ID_WIDTH-1:0]          rsp_handle_id,
    output logic [HANDLE_VALUE_WIDTH-1:0]       rsp_handle_value,
    output logic [SLA_WIDTH-1:0]                rsp_sla,
    output logic                                rsp_flushed,
    output logic [SDMQ_RSP_ERR_WIDTH-1:0]       rsp_pw_err
);

    assign rsp_en           = req_en;
    assign rsp_id           = req_item.id;
    assign rsp_eid          = req_data_item.eid;
    assign rsp_handle_id    = req_data_item.handle_id;
    assign rsp_handle_value = req_data_item.handle_value;
    assign rsp_flushed      = req_flushed;
    assign rsp_pw_err       = req_pw_err;

    sla_calc u_sla_calc (
        .s_pfn    (req_data_item.s_pfn  ),
        .pa       (req_item.pa        ),
        .pa_base  (req_tag_item.pa_base ),
        .sla      (rsp_sla            )
    );

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    `assert_x_value(a_rsp_data_x, rsp_en,
                    {rsp_id, rsp_eid, rsp_handle_id, rsp_handle_value,
                     rsp_sla, rsp_flushed, rsp_pw_err})
`endif

endmodule

`default_nettype wire
