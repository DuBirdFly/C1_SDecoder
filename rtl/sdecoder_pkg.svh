`ifndef _SDECODER_PKG_SVH_
`define _SDECODER_PKG_SVH_

package sdecoder_pkg;

    localparam PA_WIDTH      = 48; // PA[47:0]

    localparam PA_BASE_WIDTH = 18; // PA[47:30]
    localparam PA_BASE_LSB   = PA_WIDTH - PA_BASE_WIDTH;    // 30: PA[47:30] 的 LSB

    localparam PA_UP_WIDTH   = 5;  // PA[34:30]

    localparam PA_HIGH_WIDTH = PA_BASE_WIDTH - PA_UP_WIDTH; // 13, PA[47:35]
    localparam PA_HIGH_LSB   = PA_BASE_LSB + PA_UP_WIDTH;   // 35: PA[47:35] 的 LSB

    typedef struct packed {
        logic [PA_BASE_WIDTH-1:0]   pa_base;
        logic [PA_UP_WIDTH-1:0]     pa_up;
    } SDTLB_TAG_ITEM_t;

    localparam EID_WIDTH            = 11;
    localparam TOKEN_ID_WIDTH       = 11;
    localparam TOKEN_VALUE_WIDTH    = 10;
    localparam S_PFN_WIDTH          = 23; // S_PFN[52:30]

    typedef struct packed {
        logic [EID_WIDTH-1:0]           eid;
        logic [TOKEN_ID_WIDTH-1:0]      token_id;
        logic [TOKEN_VALUE_WIDTH-1:0]   token_value;
        logic [S_PFN_WIDTH-1:0]         s_pfn;
    } SDTLB_DATA_ITEM_t;

    localparam SDTLB_TAG_ITEM_WIDTH = $bits(SDTLB_TAG_ITEM_t);
    localparam SDTLB_DATA_ITEM_WIDTH = $bits(SDTLB_DATA_ITEM_t);

    localparam REQ_ID_WIDTH = 8;

    typedef struct packed {
        logic [REQ_ID_WIDTH-1:0]    id;
        logic [PA_WIDTH-1:0]        pa;
    } SDTLB_REQ_ITEM_t;

    typedef struct packed {
        SDTLB_REQ_ITEM_t            req_item;
        SDTLB_TAG_ITEM_t            tag_item;
        SDTLB_DATA_ITEM_t           data_item;
    } SDTLB_HIT_ITEM_t;

    typedef struct packed {
        SDTLB_TAG_ITEM_t            tag_item;
        SDTLB_DATA_ITEM_t           data_item;
    } SDTLB_FILL_ITEM_t;

    localparam SDTLB_ENTRIES = 128;

    localparam SDIOR_ADDR_WIDTH = 4;
    localparam SDIOR_DATA_WIDTH = 64;
    localparam SDIOR_IS_PA_LSB   = 0;   // SDecoder_IS.INV_SEL_PA[47:30] 在寄存器字里的 lsb
    localparam SDIOR_PTBR_LSB    = 4;   // SDecoder_PTBR.SDT_L1_BASE[47:4] 在寄存器字里的 lsb
    localparam logic [SDIOR_ADDR_WIDTH-1:0] ADDR_SDECODER_IA = 4'd0;   // 写即触发: 置无效全部条目
    localparam logic [SDIOR_ADDR_WIDTH-1:0] ADDR_SDECODER_IS = 4'd1;   // 写即触发: 置无效 INV_SEL_PA 的条目
    localparam logic [SDIOR_ADDR_WIDTH-1:0] ADDR_SDECODER_PTBR = 4'd2;   // RW: 一级表基地址

    localparam SDMQ_DEPTH = 16;
    localparam SDMQ_RSP_ERR_WIDTH = 5;

    typedef struct packed {
        logic [PA_WIDTH-1:0]            pa;
        logic [SDMQ_DEPTH-1:0]          sdmq_start_vector;
    } SDPWU_START_t;

    typedef struct packed {
        logic [SDMQ_DEPTH-1:0]          sdmq_start_vector;
        logic [PA_BASE_WIDTH-1:0]       pa_base;
        logic [PA_UP_WIDTH-1:0]         pa_up;
        logic [EID_WIDTH-1:0]           eid;
        logic [TOKEN_ID_WIDTH-1:0]      token_id;
        logic [TOKEN_VALUE_WIDTH-1:0]   token_value;
        logic [S_PFN_WIDTH-1:0]         s_pfn;
        logic [SDMQ_RSP_ERR_WIDTH-1:0]  err;
    } SDPWU_FINISH_t;

    typedef struct packed {
        // ================================================
        // 控制类
        // ================================================

        // 1: 有效 (被申请), 0: 无效 (被弹出)
        logic                           valid;

        // 该条目被置无效 (刷新)
        // 注: 刷新是不会改变 valid 控制字段的
        logic                           flushed;

        // 该条目发起过 Page Walk
        // 注: 这次 Page Walk 可能还在进行, 也可能已经结束
        logic                           pw_start;

        // 该条目发起的 Page Walk 已结束
        // 注: 无论 PTE 是否合法
        logic                           pw_finish;

        // 任意的某个条目发起的 Page Walk 已结束, 且命中本条目
        // 注: 可能是本条目发起的 Page Walk 导致的 hit,
        //     也可能是其他条目发起的 Page Walk 导致的 hit
        // 注: 如果 Page Walk 返回的 PTE 是非法的, 则该字段维持原值
        logic                           pw_finish_hit;

        // ================================================
        // 数据类
        // ================================================

        logic [PA_WIDTH-1:0]            req_pa;
        logic [REQ_ID_WIDTH-1:0]        req_id;

        logic [PA_BASE_WIDTH-1:0]       pw_pa_base;
        logic [EID_WIDTH-1:0]           pw_eid;
        logic [TOKEN_ID_WIDTH-1:0]      pw_token_id;
        logic [TOKEN_VALUE_WIDTH-1:0]   pw_token_value;
        logic [S_PFN_WIDTH-1:0]         pw_s_pfn;
        logic [SDMQ_RSP_ERR_WIDTH-1:0]  pw_err;
    } SDMQ_ITEM_t;

    localparam SDMQ_ITEM_WIDTH = $bits(SDMQ_ITEM_t);

endpackage

`endif // _SDECODER_PKG_SVH_
