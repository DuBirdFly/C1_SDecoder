`ifndef _SDECODER_PKG_SVH_
`define _SDECODER_PKG_SVH_

package sdecoder_pkg;

    localparam PA_WIDTH             = 48; // PA[47:0]

    localparam PA_BASE_WIDTH        = 18; // PA[47:30]
    localparam PA_UP_WIDTH          = 5;  // PA[34:30]
    localparam EID_WIDTH            = 11;
    localparam HANDLE_ID_WIDTH      = 11;
    localparam HANDLE_VALUE_WIDTH   = 10;
    localparam S_PFN_WIDTH          = 23; // S_PFN[52:30]

    localparam PA_BASE_LSB   = PA_WIDTH - PA_BASE_WIDTH;    // 30: PA[47:30] 的 LSB
    localparam PA_HIGH_LSB   = PA_BASE_LSB + PA_UP_WIDTH;   // 35: PA[47:35] 的 LSB
    localparam PA_HIGH_WIDTH = PA_BASE_WIDTH - PA_UP_WIDTH; // 13, PA[47:35]

    localparam REQ_ID_WIDTH = 4;

    localparam SDTLB_ITEM_NUM = 128;

    localparam SDMQ_DEPTH = 16;
    localparam SDMQ_RSP_ERR_WIDTH = 4;

    // sdmq_rsp_err 位域含义 (见设计方案)
    localparam SDMQ_RSP_ERR_CTRL_BIT        = 3;
    localparam SDMQ_RSP_ERR_ECC_BIT         = 2;
    localparam SDMQ_RSP_ERR_OOB_BIT         = 1;
    localparam SDMQ_RSP_ERR_PTE_INVALID_BIT = 0;

    typedef struct packed {
        logic [REQ_ID_WIDTH-1:0]        id;
        logic [PA_WIDTH-1:0]            pa;
    } SDTLB_REQ_ITEM_t;

    typedef struct packed {
        logic [PA_BASE_WIDTH-1:0]       pa_base;
        logic [PA_UP_WIDTH-1:0]         pa_up;
    } SDTLB_TAG_ITEM_t;
    localparam SDTLB_TAG_ITEM_WIDTH = $bits(SDTLB_TAG_ITEM_t);

    typedef struct packed {
        logic [EID_WIDTH-1:0]           eid;
        logic [HANDLE_ID_WIDTH-1:0]     handle_id;
        logic [HANDLE_VALUE_WIDTH-1:0]  handle_value;
        logic [S_PFN_WIDTH-1:0]         s_pfn;
    } SDTLB_DATA_ITEM_t;
    localparam SDTLB_DATA_ITEM_WIDTH = $bits(SDTLB_DATA_ITEM_t);

    typedef struct packed {
        SDTLB_REQ_ITEM_t                req_item;
        SDTLB_TAG_ITEM_t                tag_item;
        SDTLB_DATA_ITEM_t               data_item;
    } SDTLB_HIT_ITEM_t;

    typedef struct packed {
        SDTLB_TAG_ITEM_t                tag_item;
        SDTLB_DATA_ITEM_t               data_item;
    } SDTLB_FILL_ITEM_t;

    typedef struct packed {
        logic [PA_WIDTH-1:0]            pa;
        logic [SDMQ_DEPTH-1:0]          sdmq_start_vector;
    } SDPWU_START_t;

    typedef struct packed {
        SDTLB_TAG_ITEM_t                tag_item;
        SDTLB_DATA_ITEM_t               data_item;
        logic [SDMQ_RSP_ERR_WIDTH-1:0]  err;
        logic [SDMQ_DEPTH-1:0]          sdmq_start_vector;
    } SDPWU_FINISH_t;

    typedef struct packed {
        // ================================================
        // 控制类
        // ================================================
        logic                           valid;
        logic                           flushed;
        logic                           pw_start;
        logic                           pw_finish;
        logic                           pte_hit;

        // ================================================
        // 数据类
        // ================================================

        logic [PA_WIDTH-1:0]            req_pa;
        logic [REQ_ID_WIDTH-1:0]        req_id;

        logic [PA_BASE_WIDTH-1:0]       pw_pa_base;
        logic [EID_WIDTH-1:0]           pw_eid;
        logic [HANDLE_ID_WIDTH-1:0]     pw_handle_id;
        logic [HANDLE_VALUE_WIDTH-1:0]  pw_handle_value;
        logic [S_PFN_WIDTH-1:0]         pw_s_pfn;
        logic [SDMQ_RSP_ERR_WIDTH-1:0]  pw_err;
    } SDMQ_ITEM_t;
    localparam SDMQ_ITEM_WIDTH = $bits(SDMQ_ITEM_t);

endpackage

`endif // _SDECODER_PKG_SVH_
