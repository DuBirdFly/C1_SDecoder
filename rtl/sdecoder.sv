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
    // CAM 命中响应浅 FIFO: 存储项数 (另有 1 项输出寄存)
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
    // SLMD_CALC_CAM 输入就绪
    // =====================================================================
    logic                                       cam0_slmd_in_ready;
    logic                                       cam1_slmd_in_ready;
    logic                                       cam0_slmd_almost_full;
    logic                                       cam1_slmd_almost_full;

    // =====================================================================
    // SLMD_CALC 输入 / 输出 item
    // =====================================================================
    SDTLB_REQ_ITEM_t                            sdmq_slmd_in_req_item;
    SDTLB_TAG_ITEM_t                            sdmq_slmd_in_tag_item;
    SDTLB_DATA_ITEM_t                           sdmq_slmd_in_data_item;
    SDTLB_REQ_ITEM_t                            sdmq_slmd_out_req_item;
    SDTLB_DATA_ITEM_t                           sdmq_slmd_out_data_item;

    SDTLB_REQ_ITEM_t                            cam0_slmd_out_req_item;
    SDTLB_DATA_ITEM_t                           cam0_slmd_out_data_item;
    SDTLB_REQ_ITEM_t                            cam1_slmd_out_req_item;
    SDTLB_DATA_ITEM_t                           cam1_slmd_out_data_item;

    // =====================================================================
    // CAM 请求: 组装 SDTLB 请求, 并用响应浅 FIFO 将满 / SDMQ 将满反压
    // =====================================================================
    assign cam0_req_item.id = cam0_req_id;
    assign cam0_req_item.pa = cam0_req_pa;
    assign cam1_req_item.id = cam1_req_id;
    assign cam1_req_item.pa = cam1_req_pa;

    assign cam0_req_ready_en = !cam0_slmd_almost_full && !sdmq_almost_full;
    assign cam1_req_ready_en = !cam1_slmd_almost_full && !sdmq_almost_full;

    // SDMQ 响应拼成 SLMD_CALC 的 req/tag/data item
    assign sdmq_slmd_in_req_item.id            = sdmq_pop_item.req_id;
    assign sdmq_slmd_in_req_item.pa            = sdmq_pop_item.req_pa;
    assign sdmq_slmd_in_tag_item.pa_base       = sdmq_pop_item.pw_pa_base;
    assign sdmq_slmd_in_tag_item.pa_up         = '0; // SDMQ 条目未保存 pa_up, SLA 计算不需要
    assign sdmq_slmd_in_data_item.eid          = sdmq_pop_item.pw_eid;
    assign sdmq_slmd_in_data_item.handle_id    = sdmq_pop_item.pw_handle_id;
    assign sdmq_slmd_in_data_item.handle_value = sdmq_pop_item.pw_handle_value;
    assign sdmq_slmd_in_data_item.s_pfn        = sdmq_pop_item.pw_s_pfn;

    // SLMD_CALC 输出 item 拼成响应接口字段
    assign cam0_rsp_id           = cam0_slmd_out_req_item.id;
    assign cam0_rsp_eid          = cam0_slmd_out_data_item.eid;
    assign cam0_rsp_handle_id    = cam0_slmd_out_data_item.handle_id;
    assign cam0_rsp_handle_value = cam0_slmd_out_data_item.handle_value;
    assign cam1_rsp_id           = cam1_slmd_out_req_item.id;
    assign cam1_rsp_eid          = cam1_slmd_out_data_item.eid;
    assign cam1_rsp_handle_id    = cam1_slmd_out_data_item.handle_id;
    assign cam1_rsp_handle_value = cam1_slmd_out_data_item.handle_value;
    assign sdmq_rsp_id           = sdmq_slmd_out_req_item.id;
    assign sdmq_rsp_eid          = sdmq_slmd_out_data_item.eid;
    assign sdmq_rsp_handle_id    = sdmq_slmd_out_data_item.handle_id;
    assign sdmq_rsp_handle_value = sdmq_slmd_out_data_item.handle_value;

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
    slmd_calc #(
        .FIFO_DEPTH     (CAM_SLMD_FIFO_DEPTH        )
    ) u_slmd_calc_cam0 (
        .clk            (clk                        ),
        .rst_n          (rst_n                      ),

        .in_valid       (cam0_hit_en                ),
        .in_ready       (cam0_slmd_in_ready         ),
        .almost_full    (cam0_slmd_almost_full      ),
        .in_req_item    (cam0_hit_req_item          ),
        .in_tag_item    (cam0_hit_tag_item          ),
        .in_data_item   (cam0_hit_data_item         ),
        .in_err         ('0                         ),
        .in_flushed     (1'b0                       ),

        .out_valid      (cam0_rsp_valid             ),
        .out_ready      (cam0_rsp_ready             ),
        .out_req_item   (cam0_slmd_out_req_item     ),
        .out_tag_item   (                           ),
        .out_data_item  (cam0_slmd_out_data_item    ),
        .out_sla        (cam0_rsp_sla               ),
        .out_err        (                           ),
        .out_flushed    (                           )
    );

    // =====================================================================
    // SLMD_CALC_CAM[1]
    // =====================================================================
    slmd_calc #(
        .FIFO_DEPTH     (CAM_SLMD_FIFO_DEPTH        )
    ) u_slmd_calc_cam1 (
        .clk            (clk                        ),
        .rst_n          (rst_n                      ),

        .in_valid       (cam1_hit_en                ),
        .in_ready       (cam1_slmd_in_ready         ),
        .almost_full    (cam1_slmd_almost_full      ),
        .in_req_item    (cam1_hit_req_item          ),
        .in_tag_item    (cam1_hit_tag_item          ),
        .in_data_item   (cam1_hit_data_item         ),
        .in_err         ('0                         ),
        .in_flushed     (1'b0                       ),

        .out_valid      (cam1_rsp_valid             ),
        .out_ready      (cam1_rsp_ready             ),
        .out_req_item   (cam1_slmd_out_req_item     ),
        .out_tag_item   (                           ),
        .out_data_item  (cam1_slmd_out_data_item    ),
        .out_sla        (cam1_rsp_sla               ),
        .out_err        (                           ),
        .out_flushed    (                           )
    );

    // =====================================================================
    // SLMD_CALC_SDMQ
    // =====================================================================
    slmd_calc #(
        .FIFO_DEPTH     (0                          )
    ) u_slmd_calc_sdmq (
        .clk            (clk                        ),
        .rst_n          (rst_n                      ),

        .in_valid       (sdmq_pop_valid             ),
        .in_ready       (sdmq_pop_ready             ),
        .almost_full    (                           ),
        .in_req_item    (sdmq_slmd_in_req_item      ),
        .in_tag_item    (sdmq_slmd_in_tag_item      ),
        .in_data_item   (sdmq_slmd_in_data_item     ),
        .in_err         (sdmq_pop_item.pw_err       ),
        .in_flushed     (sdmq_pop_item.flushed      ),

        .out_valid      (sdmq_rsp_valid             ),
        .out_ready      (sdmq_rsp_ready             ),
        .out_req_item   (sdmq_slmd_out_req_item     ),
        .out_tag_item   (                           ),
        .out_data_item  (sdmq_slmd_out_data_item    ),
        .out_sla        (sdmq_rsp_sla               ),
        .out_err        (sdmq_rsp_err               ),
        .out_flushed    (sdmq_rsp_flushed           )
    );

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // =====================================================================
    // CAM 请求 / 响应
    // =====================================================================
    `assert_clk(a_cam0_hit_accept, (cam0_hit_en |-> cam0_slmd_in_ready))
    `assert_clk(a_cam1_hit_accept, (cam1_hit_en |-> cam1_slmd_in_ready))

    // 响应浅 FIFO 将满时反压请求
    `assert_clk(a_cam0_fifo_almost_full_blocks, (cam0_slmd_almost_full |-> !cam0_req_ready))
    `assert_clk(a_cam1_fifo_almost_full_blocks, (cam1_slmd_almost_full |-> !cam1_req_ready))

    // SDMQ 将满时两路 CAM 请求都不应被接收
    `assert_clk(a_almost_full_blocks_cam0, (sdmq_almost_full |-> !cam0_req_ready))
    `assert_clk(a_almost_full_blocks_cam1, (sdmq_almost_full |-> !cam1_req_ready))
`endif

endmodule

`default_nettype wire
