`ifndef _SDPWU_PKG_SVH_
`define _SDPWU_PKG_SVH_

package sdpwu_pkg;

    import sdecoder_pkg::*;

    localparam SDPWU_NUM = 4;
    localparam PW_ID_WIDTH = $clog2(SDPWU_NUM);

    localparam PW_RDATA_WIDTH = 256;
    localparam PW_RDATA_ERR_WIDTH = 3;

    localparam PW_FINISH_ERR_BIT_CTRL        = 3;
    localparam PW_FINISH_ERR_BIT_ECC         = 2;
    localparam PW_FINISH_ERR_BIT_OOB         = 1;
    localparam PW_FINISH_ERR_BIT_PTE_INVALID = 0;

    localparam PW_RDATA_ERR_BIT_CTRL = 2;
    localparam PW_RDATA_ERR_BIT_ECC  = 1;
    localparam PW_RDATA_ERR_BIT_OOB  = 0;

    localparam L2_BASE_WIDTH = PA_WIDTH - 3; // SDT_L2_BASE[47:3]

    // =========================================================================
    // 一级表表项/二级表表项
    // =========================================================================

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

    // =========================================================================
    // 一级表参数
    // =========================================================================

    // 一级表 PTE 的位宽, 目前固定为 128bit (16B)
    // PTE_L1_BIT_WIDTH = 128
    localparam PTE_L1_BIT_WIDTH = $bits(SDPWU_PTE_L1_t);

    // 一级表 PTE 的字节宽度
    // PTE_L1_BYTE_WIDTH = 128 / 8 = 16
    localparam PTE_L1_BYTE_WIDTH = PTE_L1_BIT_WIDTH / 8;

    // 一次访存可以拿到的 PTE_L1 的数量
    // PTE_L1_NUM = 256 / 128 = 2
    localparam PTE_L1_NUM = PW_RDATA_WIDTH / PTE_L1_BIT_WIDTH;

    // 一级表在访存总线 (通常访存每个 addr 都表示 1-Byte) 上对齐的宽度
    // PTE_L1_BYTE_LSB = $clog2(16) = 4
    localparam PTE_L1_BYTE_LSB = $clog2(PTE_L1_BYTE_WIDTH);

    // 用于在一次访存拿到的 PTE_L1 中选出实际用到的 PTE_L1
    // PTE_L1_SEL_WIDTH = $clog2(2) = 1
    localparam PTE_L1_SEL_WIDTH = $clog2(PTE_L1_NUM);

    // =========================================================================
    // 二级表参数
    // =========================================================================

    // 二级表 PTE 的位宽, 目前固定为 64bit (8B)
    // PTE_L2_BIT_WIDTH = 64
    localparam PTE_L2_BIT_WIDTH = $bits(SDPWU_PTE_L2_t);

    // 二级表 PTE 的字节宽度
    // PTE_L2_BYTE_WIDTH = 64 / 8 = 8
    localparam PTE_L2_BYTE_WIDTH = PTE_L2_BIT_WIDTH / 8;

    // 一次访存可以拿到的 PTE_L2 的数量
    // PTE_L2_NUM = 256 / 64 = 4
    localparam PTE_L2_NUM = PW_RDATA_WIDTH / PTE_L2_BIT_WIDTH;

    // PTE_L2_BYTE_LSB = $clog2(8) = 3
    localparam PTE_L2_BYTE_LSB = $clog2(PTE_L2_BYTE_WIDTH);

    // 用于在一次访存拿到的 PTE_L2 中选出实际用到的 PTE_L2
    // PTE_L2_SEL_WIDTH = $clog2(4) = 2
    localparam PTE_L2_SEL_WIDTH = $clog2(PTE_L2_NUM);


endpackage

`endif // _SDPWU_PKG_SVH_
