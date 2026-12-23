`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`include "sdior_pkg.svh"
`default_nettype none

// SDecoder 顶层
//   - SDTLB: 两路 CAM 查表, 命中走 SLMD_CALC_CAM, 未命中送 SDMQ
//   - SDMQ: 未命中队列, 与 SDPWU_TOP 完成 Page Walk 握手, 并负责装填 SDTLB
//   - SDPWU_TOP: Page Walk 访存
//   - SDIOR: 配置与刷新
//   - SLMD_CALC: 3 个实例, 分别拼装 cam0 / cam1 / sdmq 响应

module sdecoder
import sdecoder_pkg::*;
import sdpwu_pkg::*;
import sdior_pkg::*;
(
    input  logic                                clk,
    input  logic                                rst_n,

    // =====================================================================
    // CAM[0] 请求
    // =====================================================================
    input  logic                                cam0_req_valid,
    output logic                                cam0_req_ready,
    input  logic [REQ_ID_WIDTH-1:0]             cam0_req_id,
    input  logic [PA_WIDTH-1:0]                 cam0_req_pa,

    // CAM[0] 响应
    input  logic                                cam0_rsp_ready,
    output logic                                cam0_rsp_valid,
    output logic [REQ_ID_WIDTH-1:0]             cam0_rsp_id,
    output logic [EID_WIDTH-1:0]                cam0_rsp_eid,
    output logic [HANDLE_ID_WIDTH-1:0]          cam0_rsp_handle_id,
    output logic [HANDLE_VALUE_WIDTH-1:0]       cam0_rsp_handle_value,
    output logic [SLA_WIDTH-1:0]                cam0_rsp_sla,

    // =====================================================================
    // CAM[1] 请求
    // =====================================================================
    input  logic                                cam1_req_valid,
    output logic                                cam1_req_ready,
    input  logic [REQ_ID_WIDTH-1:0]             cam1_req_id,
    input  logic [PA_WIDTH-1:0]                 cam1_req_pa,

    // CAM[1] 响应
    input  logic                                cam1_rsp_ready,
    output logic                                cam1_rsp_valid,
    output logic [REQ_ID_WIDTH-1:0]             cam1_rsp_id,
    output logic [EID_WIDTH-1:0]                cam1_rsp_eid,
    output logic [HANDLE_ID_WIDTH-1:0]          cam1_rsp_handle_id,
    output logic [HANDLE_VALUE_WIDTH-1:0]       cam1_rsp_handle_value,
    output logic [SLA_WIDTH-1:0]                cam1_rsp_sla,

    // =====================================================================
    // SDMQ 响应
    // =====================================================================
    input  logic                                sdmq_rsp_ready,
    output logic                                sdmq_rsp_valid,
    output logic [REQ_ID_WIDTH-1:0]             sdmq_rsp_id,
    output logic [EID_WIDTH-1:0]                sdmq_rsp_eid,
    output logic [HANDLE_ID_WIDTH-1:0]          sdmq_rsp_handle_id,
    output logic [HANDLE_VALUE_WIDTH-1:0]       sdmq_rsp_handle_value,
    output logic [SLA_WIDTH-1:0]                sdmq_rsp_sla,
    output logic [SDMQ_RSP_ERR_WIDTH-1:0]       sdmq_rsp_err,
    output logic                                sdmq_rsp_flushed,

    // =====================================================================
    // Page Walk 访存 (读地址通道)
    // =====================================================================
    output logic [PW_ID_WIDTH-1:0]              pw_mem_raddr_id,
    output logic [PA_WIDTH-1:0]                 pw_mem_raddr,
    output logic                                pw_mem_raddr_valid,
    input  logic                                pw_mem_raddr_ready,

    // =====================================================================
    // Page Walk 访存 (读数据通道)
    // =====================================================================
    input  logic [PW_ID_WIDTH-1:0]              pw_mem_rdata_id,
    input  logic [PW_RDATA_WIDTH-1:0]           pw_mem_rdata,
    input  logic [PW_RDATA_ERR_WIDTH-1:0]       pw_mem_rdata_err,
    input  logic                                pw_mem_rdata_valid,
    output logic                                pw_mem_rdata_ready,

    // =====================================================================
    // 寄存器配置接口 (IOR)
    // =====================================================================
    input  logic                                ior_en,
    input  logic                                ior_write,
    input  logic [SDIOR_ADDR_WIDTH-1:0]         ior_waddr,
    input  logic [SDIOR_DATA_WIDTH-1:0]         ior_wdata,
    input  logic [SDIOR_ADDR_WIDTH-1:0]         ior_raddr,
    output logic [SDIOR_DATA_WIDTH-1:0]         ior_rdata
);

    // =====================================================================
    // CAM 命中响应浅 FIFO 深度
    // =====================================================================
    localparam CAM_SLMD_FIFO_DEPTH = 3;

    // =====================================================================
    // SDTLB 互连
    // =====================================================================
    SDTLB_REQ_ITEM_t                            cam0_req_item;
    SDTLB_REQ_ITEM_t                            cam1_req_item;
    logic                                       cam0_req_ready_en;
    logic                                       cam1_req_ready_en;

    logic                                       cam0_hit_en;
    SDTLB_REQ_ITEM_t                            cam0_hit_req_item;
    SDTLB_TAG_ITEM_t                            cam0_hit_tag_item;
    SDTLB_DATA_ITEM_t                           cam0_hit_data_item;
    logic                                       cam0_miss_en;
    SDTLB_REQ_ITEM_t                            cam0_miss_item;

    logic                                       cam1_hit_en;
    SDTLB_REQ_ITEM_t                            cam1_hit_req_item;
    SDTLB_TAG_ITEM_t                            cam1_hit_tag_item;
    SDTLB_DATA_ITEM_t                           cam1_hit_data_item;
    logic                                       cam1_miss_en;
    SDTLB_REQ_ITEM_t                            cam1_miss_item;

    logic                                       fill_valid;
    logic                                       fill_ready;
    SDTLB_TAG_ITEM_t                            fill_tag_item;
    SDTLB_DATA_ITEM_t                           fill_data_item;

    // =====================================================================
    // SDMQ 互连
    // =====================================================================
    logic                                       sdmq_almost_full;
    logic                                       sdmq_pop_valid;
    logic                                       sdmq_pop_ready;
    SDMQ_ITEM_t                                 sdmq_pop_item;

    // =====================================================================
    // SDMQ <-> SDPWU_TOP
    // =====================================================================
    logic                                       pw_start_valid;
    logic                                       pw_start_ready;
    SDPWU_START_t                               pw_start_item;
    logic                                       pw_finish_valid;
    logic                                       pw_finish_ready;
    SDPWU_FINISH_t                              pw_finish_item;

    // =====================================================================
    // SDIOR 互连
    // =====================================================================
    logic [PA_WIDTH-1:0]                        sdt_l1_base;
    logic                                       flush_en;
    logic                                       flush_all;
    logic                                       flush_sel;
    logic [PA_BASE_WIDTH-1:0]                   flush_sel_pa;

    // =====================================================================
    // SLMD_CALC_CAM 互连
    // =====================================================================
    logic                                       cam0_slmd_en;
    SLMD_ITEM_t                                 cam0_slmd_item;
    logic                                       cam0_rsp_fifo_full;
    logic                                       cam0_rsp_fifo_empty;
    SLMD_ITEM_t                                 cam0_rsp_fifo_rd_data;
    logic                                       cam0_rsp_fifo_rd_en;

    logic                                       cam1_slmd_en;
    SLMD_ITEM_t                                 cam1_slmd_item;
    logic                                       cam1_rsp_fifo_full;
    logic                                       cam1_rsp_fifo_empty;
    SLMD_ITEM_t                                 cam1_rsp_fifo_rd_data;
    logic                                       cam1_rsp_fifo_rd_en;

    // =====================================================================
    // CAM 请求: 组装 SDTLB 请求, 并用响应浅 FIFO 将满 / SDMQ 将满反压
    // =====================================================================
    assign cam0_req_item.id = cam0_req_id;
    assign cam0_req_item.pa = cam0_req_pa;
    assign cam1_req_item.id = cam1_req_id;
    assign cam1_req_item.pa = cam1_req_pa;

    // 有响应待取走且响应端未 ready 时反压请求, 避免在途命中写爆响应 FIFO
    assign cam0_req_ready_en = !(cam0_rsp_valid && !cam0_rsp_ready) && !sdmq_almost_full;
    assign cam1_req_ready_en = !(cam1_rsp_valid && !cam1_rsp_ready) && !sdmq_almost_full;

    // =====================================================================
    // SDTLB
    // =====================================================================
    sdtlb u_sdtlb (
        .clk                (clk                        ),
        .rst_n              (rst_n                      ),

        .cam0_req_ready_en  (cam0_req_ready_en          ),
        .cam0_req_valid     (cam0_req_valid             ),
        .cam0_req_ready     (cam0_req_ready             ),
        .cam0_req_item      (cam0_req_item              ),
        .cam0_hit_en        (cam0_hit_en                ),
        .cam0_hit_req_item  (cam0_hit_req_item          ),
        .cam0_hit_tag_item  (cam0_hit_tag_item          ),
        .cam0_hit_data_item (cam0_hit_data_item         ),
        .cam0_miss_en       (cam0_miss_en               ),
        .cam0_miss_item     (cam0_miss_item             ),

        .cam1_req_ready_en  (cam1_req_ready_en          ),
        .cam1_req_valid     (cam1_req_valid             ),
        .cam1_req_ready     (cam1_req_ready             ),
        .cam1_req_item      (cam1_req_item              ),
        .cam1_hit_en        (cam1_hit_en                ),
        .cam1_hit_req_item  (cam1_hit_req_item          ),
        .cam1_hit_tag_item  (cam1_hit_tag_item          ),
        .cam1_hit_data_item (cam1_hit_data_item         ),
        .cam1_miss_en       (cam1_miss_en               ),
        .cam1_miss_item     (cam1_miss_item             ),

        .fill_valid         (fill_valid                 ),
        .fill_ready         (fill_ready                 ),
        .fill_tag_item      (fill_tag_item              ),
        .fill_data_item     (fill_data_item             ),

        .flush_en           (flush_en                   ),
        .flush_all          (flush_all                  ),
        .flush_sel          (flush_sel                  ),
        .flush_sel_pa       (flush_sel_pa               )
    );

    // =====================================================================
    // SDMQ
    // =====================================================================
    sdmq u_sdmq (
        .clk                    (clk                            ),
        .rst_n                  (rst_n                          ),

        .cam0_miss_en           (cam0_miss_en                   ),
        .cam0_miss_item         (cam0_miss_item                 ),
        .cam1_miss_en           (cam1_miss_en                   ),
        .cam1_miss_item         (cam1_miss_item                 ),

        .almost_full            (sdmq_almost_full               ),

        .fill_sdtlb_valid       (fill_valid                     ),
        .fill_sdtlb_ready       (fill_ready                     ),
        .fill_sdtlb_tag_item    (fill_tag_item                  ),
        .fill_sdtlb_data_item   (fill_data_item                 ),

        .sdmq_pop_valid         (sdmq_pop_valid                 ),
        .sdmq_pop_ready         (sdmq_pop_ready                 ),
        .sdmq_pop_item          (sdmq_pop_item                  ),

        .pw_start_valid         (pw_start_valid                 ),
        .pw_start_ready         (pw_start_ready                 ),
        .pw_start_item          (pw_start_item                  ),

        .pw_finish_valid        (pw_finish_valid                ),
        .pw_finish_ready        (pw_finish_ready                ),
        .pw_finish_item         (pw_finish_item                 ),

        .flush_en               (flush_en                       ),
        .flush_all              (flush_all                      ),
        .flush_sel              (flush_sel                      ),
        .flush_sel_pa           (flush_sel_pa                   )
    );

    // =====================================================================
    // SDPWU_TOP
    // =====================================================================
    sdpwu_top u_sdpwu_top (
        .clk                    (clk                            ),
        .rst_n                  (rst_n                          ),

        .sdt_l1_base            (sdt_l1_base                    ),

        .pw_mem_raddr_id        (pw_mem_raddr_id                ),
        .pw_mem_raddr           (pw_mem_raddr                   ),
        .pw_mem_raddr_valid     (pw_mem_raddr_valid             ),
        .pw_mem_raddr_ready     (pw_mem_raddr_ready             ),

        .pw_mem_rdata_id        (pw_mem_rdata_id                ),
        .pw_mem_rdata           (pw_mem_rdata                   ),
        .pw_mem_rdata_err       (pw_mem_rdata_err               ),
        .pw_mem_rdata_valid     (pw_mem_rdata_valid             ),
        .pw_mem_rdata_ready     (pw_mem_rdata_ready             ),

        .pw_start_valid         (pw_start_valid                 ),
        .pw_start_ready         (pw_start_ready                 ),
        .pw_start_item          (pw_start_item                  ),

        .pw_finish_ready        (pw_finish_ready                ),
        .pw_finish_valid        (pw_finish_valid                ),
        .pw_finish_item         (pw_finish_item                 )
    );

    // =====================================================================
    // SDIOR
    // =====================================================================
    sdior u_sdior (
        .clk            (clk                ),
        .rst_n          (rst_n              ),

        .ior_en         (ior_en             ),
        .ior_write      (ior_write          ),
        .ior_waddr      (ior_waddr          ),
        .ior_wdata      (ior_wdata          ),
        .ior_raddr      (ior_raddr          ),
        .ior_rdata      (ior_rdata          ),

        .sdt_l1_base    (sdt_l1_base        ),

        .flush_en       (flush_en           ),
        .flush_all      (flush_all          ),
        .flush_sel      (flush_sel          ),
        .flush_sel_pa   (flush_sel_pa       )
    );

    // =====================================================================
    // SLMD_CALC_CAM[0]
    // =====================================================================
    slmd_calc u_slmd_calc_cam0 (
        .clk                (clk                    ),
        .rst_n              (rst_n                  ),

        .req_en             (cam0_hit_en            ),
        .req_item           (cam0_hit_req_item      ),
        .req_tag_item       (cam0_hit_tag_item      ),
        .req_data_item      (cam0_hit_data_item     ),
        .req_flushed        (                       ),
        .req_pw_err         (                       ),

        .rsp_slmd_en        (cam0_slmd_en           ),
        .rsp_slmd_item      (cam0_slmd_item         )
    );

    sdecoder_syn_fifo #(
        .WIDTH              ($bits(SLMD_ITEM_t)     ),
        .DEPTH              (CAM_SLMD_FIFO_DEPTH    )
    ) u_cam0_fifo (
        .clk                (clk                    ),
        .rst_n              (rst_n                  ),

        .wr_en              (cam0_slmd_en           ),
        .wrdata             (cam0_slmd_item         ),

        .rd_en              (cam0_rsp_fifo_rd_en    ),
        .rd_data            (cam0_rsp_fifo_rd_data  ),

        .full               (cam0_rsp_fifo_full     ),
        .almost_full        (                       ),
        .empty              (cam0_rsp_fifo_empty    ),
        .almost_empty       (                       )
    );

    assign cam0_rsp_fifo_rd_en   = cam0_rsp_valid && cam0_rsp_ready;
    assign cam0_rsp_valid        = !cam0_rsp_fifo_empty;
    assign cam0_rsp_id           = cam0_rsp_fifo_rd_data.id;
    assign cam0_rsp_eid          = cam0_rsp_fifo_rd_data.eid;
    assign cam0_rsp_handle_id    = cam0_rsp_fifo_rd_data.handle_id;
    assign cam0_rsp_handle_value = cam0_rsp_fifo_rd_data.handle_value;
    assign cam0_rsp_sla          = cam0_rsp_fifo_rd_data.sla;

    // =====================================================================
    // SLMD_CALC_CAM[1]
    // =====================================================================
    slmd_calc u_slmd_calc_cam1 (
        .clk                (clk                    ),
        .rst_n              (rst_n                  ),

        .req_en             (cam1_hit_en            ),
        .req_item           (cam1_hit_req_item      ),
        .req_tag_item       (cam1_hit_tag_item      ),
        .req_data_item      (cam1_hit_data_item     ),
        .req_flushed        (                       ),
        .req_pw_err         (                       ),

        .rsp_slmd_en        (cam1_slmd_en           ),
        .rsp_slmd_item      (cam1_slmd_item         )
    );

    sdecoder_syn_fifo #(
        .WIDTH              ($bits(SLMD_ITEM_t)     ),
        .DEPTH              (CAM_SLMD_FIFO_DEPTH    )
    ) u_cam1_fifo (
        .clk                (clk                    ),
        .rst_n              (rst_n                  ),

        .wr_en              (cam1_slmd_en           ),
        .wrdata             (cam1_slmd_item         ),

        .rd_en              (cam1_rsp_fifo_rd_en    ),
        .rd_data            (cam1_rsp_fifo_rd_data  ),

        .full               (cam1_rsp_fifo_full     ),
        .almost_full        (                       ),
        .empty              (cam1_rsp_fifo_empty    ),
        .almost_empty       (                       )
    );

    assign cam1_rsp_fifo_rd_en   = cam1_rsp_valid && cam1_rsp_ready;
    assign cam1_rsp_valid        = !cam1_rsp_fifo_empty;
    assign cam1_rsp_id           = cam1_rsp_fifo_rd_data.id;
    assign cam1_rsp_eid          = cam1_rsp_fifo_rd_data.eid;
    assign cam1_rsp_handle_id    = cam1_rsp_fifo_rd_data.handle_id;
    assign cam1_rsp_handle_value = cam1_rsp_fifo_rd_data.handle_value;
    assign cam1_rsp_sla          = cam1_rsp_fifo_rd_data.sla;

    // =====================================================================
    // SLMD_CALC_SDMQ
    // =====================================================================
    // [TODO] 先不管 SDMQ 那边的
    assign sdmq_pop_ready = 1'b0;

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // =====================================================================
    // CAM 请求 / 响应
    // =====================================================================
    `assert_clk(a_cam0_hit_accept, (cam0_hit_en |-> !cam0_rsp_fifo_full))
    `assert_clk(a_cam1_hit_accept, (cam1_hit_en |-> !cam1_rsp_fifo_full))

    // 响应未取走时反压请求
    `assert_clk(a_cam0_rsp_backpressure_blocks,
                ((cam0_rsp_valid & !cam0_rsp_ready) |-> !cam0_req_ready))
    `assert_clk(a_cam1_rsp_backpressure_blocks,
                ((cam1_rsp_valid & !cam1_rsp_ready) |-> !cam1_req_ready))

    // SDMQ 将满时两路 CAM 请求都不应被接收
    `assert_clk(a_almost_full_blocks_cam0, (sdmq_almost_full |-> !cam0_req_ready))
    `assert_clk(a_almost_full_blocks_cam1, (sdmq_almost_full |-> !cam1_req_ready))

    // CAM 响应 valid / 荷载保持
    `assert_clk(a_cam0_rsp_valid_hold, ((cam0_rsp_valid & !cam0_rsp_ready) |=> cam0_rsp_valid))
    `assert_clk(a_cam0_rsp_item_stable,
                ((cam0_rsp_valid & !cam0_rsp_ready) |=>
                 $stable({cam0_rsp_id, cam0_rsp_eid, cam0_rsp_handle_id,
                          cam0_rsp_handle_value, cam0_rsp_sla})))
    `assert_clk(a_cam1_rsp_valid_hold, ((cam1_rsp_valid & !cam1_rsp_ready) |=> cam1_rsp_valid))
    `assert_clk(a_cam1_rsp_item_stable,
                ((cam1_rsp_valid & !cam1_rsp_ready) |=>
                 $stable({cam1_rsp_id, cam1_rsp_eid, cam1_rsp_handle_id,
                          cam1_rsp_handle_value, cam1_rsp_sla})))
`endif

endmodule

`default_nettype wire
