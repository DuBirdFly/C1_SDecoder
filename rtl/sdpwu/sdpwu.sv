`default_nettype none

// SDPWU: 单个 Page Walk 子状态机 (见设计方案 "SDPWU" 一节)
//   一次处理一个未命中请求, 最多访存 2 次: 先读一级表, 段式命中就结束; 否则再读二级表
//
//   IDLE -> L1_RD_ADDR -> L1_RD_DATA -> L1_CHK
//        -> L2_RD_ADDR -> L2_RD_DATA -> L2_CHK -> FINISH -> IDLE

module sdpwu
import sdecoder_pkg::*;
import sdpwu_pkg::*;
#(
    parameter int unsigned PWU_ID = 0
)(
    input  logic                                clk,
    input  logic                                rst_n,

    // 一级表基地址
    input  logic [PA_WIDTH-1:0]                 sdt_l1_base,

    // 访存接口 (读地址通道)
    output logic [PW_ID_WIDTH-1:0]              pw_mem_raddr_id,
    output logic [PA_WIDTH-1:0]                 pw_mem_raddr,
    output logic                                pw_mem_raddr_valid,
    input  logic                                pw_mem_raddr_ready,

    // 访存接口 (读数据通道)
    input  logic [PW_ID_WIDTH-1:0]              pw_mem_rdata_id,
    input  logic [PW_RDATA_WIDTH-1:0]           pw_mem_rdata,
    input  logic [PW_RDATA_ERR_WIDTH-1:0]       pw_mem_rdata_err,
    input  logic                                pw_mem_rdata_valid,
    output logic                                pw_mem_rdata_ready,

    // start 握手
    output logic                                start_valid,
    input  logic                                start_ready,
    input  SDPWU_START_t                        start_item,

    // finish 握手
    input  logic                                finish_ready,
    output logic                                finish_valid,
    output SDPWU_FINISH_t                       finish_item
);

    SDPWU_PTE_L1_t pte_l1 [PTE_L1_NUM];
    SDPWU_PTE_L2_t pte_l2 [PTE_L2_NUM];

    genvar genvar_i;
    genvar genvar_j;
    generate
        for (genvar_i = 0; genvar_i < PTE_L1_NUM; genvar_i++) begin : g_pte_l1
            assign pte_l1[genvar_i] = pw_mem_rdata[genvar_i*PTE_L1_WIDTH +: PTE_L1_WIDTH];
        end
        for (genvar_j = 0; genvar_j < PTE_L2_NUM; genvar_j++) begin : g_pte_l2
            assign pte_l2[genvar_j] = pw_mem_rdata[genvar_j*PTE_L2_WIDTH +: PTE_L2_WIDTH];
        end
    endgenerate

    typedef enum logic [2:0] {
        S_IDLE,
        S_SDT_L1_RD_ADDR,
        S_SDT_L1_RD_DATA,
        S_SDT_L1_ITEM_CHK,
        S_SDT_L2_RD_ADDR,
        S_SDT_L2_RD_DATA,
        S_SDT_L2_ITEM_CHK,
        S_FINISH
    } STATE_e;

endmodule

`default_nettype wire
