`ifndef _SDPWU_PKG_SVH_
`define _SDPWU_PKG_SVH_

package sdpwu_pkg;

    import sdecoder_pkg::*;

    localparam SDPWU_NUM = 4;
    localparam PW_ID_WIDTH = $clog2(SDPWU_NUM);

    localparam PW_RDATA_WIDTH = 256;
    localparam PW_RDATA_ERR_WIDTH = 3;

    // sdmq_rsp_err 位域含义 (见设计方案)
    localparam SDMQ_RSP_ERR_CTRL_BIT        = 3;
    localparam SDMQ_RSP_ERR_ECC_BIT         = 2;
    localparam SDMQ_RSP_ERR_OOB_BIT         = 1;
    localparam SDMQ_RSP_ERR_PTE_INVALID_BIT = 0;

    // pw_mem_rdata_err 位域含义 (见设计方案)
    localparam PW_RDATA_ERR_CTRL_BIT = 2;
    localparam PW_RDATA_ERR_ECC_BIT  = 1;
    localparam PW_RDATA_ERR_OOB_BIT  = 0;

    localparam L2_BASE_WIDTH = PA_WIDTH - 3; // SDT_L2_BASE[47:3]

    // 注: 一级表条目固定 16B, 修改时注意不要溢出或是缺失
    typedef struct packed {
        logic [15:0]                    rsvd;
        logic [L2_BASE_WIDTH-1:0]       l2_base;
        logic [EID_WIDTH-1:0]           eid;
        logic [HANDLE_ID_WIDTH-1:0]     handle_id;
        logic [HANDLE_VALUE_WIDTH-1:0]  handle_value;
        logic [S_PFN_WIDTH-1:0]         s_pfn;
        logic [PA_UP_WIDTH-1:0]         seg_len;
        logic [PA_UP_WIDTH-1:0]         seg_base;
        logic                           type_bit;
        logic                           valid;
    } SDPWU_PTE_L1_t;

    // 注: 二级表条目固定 8B, 修改时注意不要溢出或是缺失
    typedef struct packed {
        logic [7:0]                     rsvd;
        logic [EID_WIDTH-1:0]           eid;
        logic [HANDLE_ID_WIDTH-1:0]     handle_id;
        logic [HANDLE_VALUE_WIDTH-1:0]  handle_value;
        logic [S_PFN_WIDTH-1:0]         s_pfn;
        logic                           valid;
    } SDPWU_PTE_L2_t;



endpackage

`endif // _SDPWU_PKG_SVH_
