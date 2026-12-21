`default_nettype none

// SDPWU: 单个 Page Walk 子状态机 (见设计方案 "SDPWU" 一节)
//   一次处理一个未命中请求, 最多访存 2 次: 先读一级表, 段式命中就结束; 否则再读二级表
//
//   IDLE -> L1_RD_ADDR -> L1_RD_DATA -> L1_CHK
//        -> L2_RD_ADDR -> L2_RD_DATA -> L2_CHK -> FINISH -> IDLE

// [WARN] 该版本先不做激进的参数化, 因为需要需要参数运算的地方实在是太多了, 人脑一下子处理不完这么多

module sdpwu
import sdecoder_pkg::*;
import sdpwu_pkg::*;
#(
    parameter PWU_ID = 0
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

    // =========================================================================
    // 一级表 PTE (用于段式命中判定)
    // =========================================================================

    SDPWU_PTE_L1_t rdata_pte_l1 [PTE_L1_NUM];
    SDPWU_PTE_L1_t rdata_pte_l1_sel;
    SDPWU_PTE_L1_t rdata_pte_l1_r;

    genvar genvar_i_pte_l1;
    generate
        for (genvar_i_pte_l1 = 0; genvar_i_pte_l1 < PTE_L1_NUM; genvar_i_pte_l1++) begin : g_pte_l1
            assign rdata_pte_l1[genvar_i_pte_l1] = pw_mem_rdata[genvar_i_pte_l1*PTE_L1_BIT_WIDTH +: PTE_L1_BIT_WIDTH];
        end
    endgenerate

    // =========================================================================

    SDPWU_START_t start_item_r;
    SDPWU_FINISH_t finish_item_r;

    wire [PA_WIDTH-1:0] pte_l1_addr;
    wire [PTE_L1_SEL_WIDTH-1:0] pte_l1_sel;
    wire [PA_WIDTH-1:0] pte_l2_addr;
    wire [PTE_L2_SEL_WIDTH-1:0] pte_l2_sel;

    sdpwu_pte_l1_addr u_pte_l1_addr (
        .sdt_l1_base (sdt_l1_base    ),
        .pw_start_pa (start_item_r.pa),
        .pte_l1_addr (pte_l1_addr    ),
        .pte_l1_sel  (pte_l1_sel     )
    );

    sdpwu_pte_l2_addr u_pte_l2_addr (
        .sdt_l2_base ({rdata_pte_l1_r.l2_base, 3'h0}),
        .pw_start_pa (start_item_r.pa               ),
        .pte_l2_addr (pte_l2_addr                   ),
        .pte_l2_sel  (pte_l2_sel                    )
    );

    sdecoder_mux #(
        .N     (PTE_L1_NUM      ),
        .WIDTH (PTE_L1_BIT_WIDTH)
    ) u_mux_pte_l1 (
        .sel  (pte_l1_sel      ),
        .din  (rdata_pte_l1    ),
        .dout (rdata_pte_l1_sel)
    );

    // 一级表读数据 -> finish_item 候选
    SDPWU_FINISH_t rdata_finish_item_l1 [PTE_L1_NUM];
    SDPWU_FINISH_t rdata_finish_item_l1_sel;

    sdpwu_sdt_l1_rdata_to_pw_finish_item u_sdt_l1_rdata_to_pw_finish_item (
        .pw_mem_rdata     (pw_mem_rdata          ),
        .pw_mem_rdata_err (pw_mem_rdata_err      ),
        .pw_start_item    (start_item_r          ),
        .pw_finish_item   (rdata_finish_item_l1  )
    );

    sdecoder_mux #(
        .N     (PTE_L1_NUM           ),
        .WIDTH ($bits(SDPWU_FINISH_t))
    ) u_mux_finish_item_l1 (
        .sel  (pte_l1_sel             ),
        .din  (rdata_finish_item_l1   ),
        .dout (rdata_finish_item_l1_sel)
    );

    // 二级表读数据 -> finish_item 候选
    SDPWU_FINISH_t rdata_finish_item_l2 [PTE_L2_NUM];
    SDPWU_FINISH_t rdata_finish_item_l2_sel;

    sdpwu_sdt_l2_rdata_to_pw_finish_item u_sdt_l2_rdata_to_pw_finish_item (
        .pw_mem_rdata     (pw_mem_rdata          ),
        .pw_mem_rdata_err (pw_mem_rdata_err      ),
        .pw_start_item    (start_item_r          ),
        .pw_finish_item   (rdata_finish_item_l2  )
    );

    sdecoder_mux #(
        .N     (PTE_L2_NUM           ),
        .WIDTH ($bits(SDPWU_FINISH_t))
    ) u_mux_finish_item_l2 (
        .sel  (pte_l2_sel             ),
        .din  (rdata_finish_item_l2   ),
        .dout (rdata_finish_item_l2_sel)
    );

    wire pte_l1_illegal = |finish_item_r.err;
    wire pte_l2_illegal = |finish_item_r.err;
    wire pte_l1_hit;

    wire [PA_UP_WIDTH-1:0] req_up = start_item_r.pa[PA_BASE_LSB +: PA_UP_WIDTH];
    wire [PA_UP_WIDTH:0] pte_l1_seg_end = {1'b0, rdata_pte_l1_r.seg_base} + {1'b0, rdata_pte_l1_r.seg_len};

    assign pte_l1_hit =
        (rdata_pte_l1_r.valid == 1'b1) &
        (rdata_pte_l1_r.type_bit == 1'b1) &
        (rdata_pte_l1_r.seg_base <= req_up) &
        ({1'b0, req_up} <= pte_l1_seg_end);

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

    STATE_e state_curr, state_next;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_curr <= S_IDLE;
        end
        else begin
            state_curr <= state_next;
        end
    end

    always_comb begin
        state_next = S_IDLE;
        case (state_curr)
            S_IDLE: begin
                if (start_valid & start_ready) begin
                    state_next = S_SDT_L1_RD_ADDR;
                end
                else begin
                    state_next = S_IDLE;
                end
            end
            S_SDT_L1_RD_ADDR: begin
                if (pw_mem_raddr_valid & pw_mem_raddr_ready) begin
                    state_next = S_SDT_L1_RD_DATA;
                end
                else begin
                    state_next = S_SDT_L1_RD_ADDR;
                end
            end
            S_SDT_L1_RD_DATA: begin
                if (pw_mem_rdata_valid & pw_mem_rdata_ready) begin
                    state_next = S_SDT_L1_ITEM_CHK;
                end
                else begin
                    state_next = S_SDT_L1_RD_DATA;
                end
            end
            S_SDT_L1_ITEM_CHK: begin
                if (pte_l1_illegal) begin
                    state_next = S_FINISH;
                end
                else if (pte_l1_hit) begin
                    state_next = S_FINISH;
                end
                else begin
                    state_next = S_SDT_L2_RD_ADDR;
                end
            end
            S_SDT_L2_RD_ADDR: begin
                if (pw_mem_raddr_valid & pw_mem_raddr_ready) begin
                    state_next = S_SDT_L2_RD_DATA;
                end
                else begin
                    state_next = S_SDT_L2_RD_ADDR;
                end
            end
            S_SDT_L2_RD_DATA: begin
                if (pw_mem_rdata_valid & pw_mem_rdata_ready) begin
                    state_next = S_SDT_L2_ITEM_CHK;
                end
                else begin
                    state_next = S_SDT_L2_RD_DATA;
                end
            end
            S_SDT_L2_ITEM_CHK: begin
                state_next = S_FINISH;
            end
            S_FINISH: begin
                if (finish_valid & finish_ready) begin
                    state_next = S_IDLE;
                end
                else begin
                    state_next = S_FINISH;
                end
            end
            default: begin
                state_next = S_IDLE;
            end
        endcase
    end

    assign start_valid          = (state_curr == S_IDLE);
    assign finish_valid         = (state_curr == S_FINISH);
    assign pw_mem_raddr_id      = PWU_ID;
    assign pw_mem_raddr_valid   = (state_curr == S_SDT_L1_RD_ADDR) |
                                  (state_curr == S_SDT_L2_RD_ADDR);
    assign pw_mem_rdata_ready   = ((state_curr == S_SDT_L1_RD_DATA) |
                                   (state_curr == S_SDT_L2_RD_DATA)) &
                                  (pw_mem_rdata_id == PWU_ID);

    always_comb begin
        pw_mem_raddr = '0;
        case (state_curr)
            S_SDT_L1_RD_ADDR: pw_mem_raddr = pte_l1_addr;
            S_SDT_L2_RD_ADDR: pw_mem_raddr = pte_l2_addr;
            default:          pw_mem_raddr = '0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (start_valid & start_ready) begin
            start_item_r <= start_item;
        end
    end

    always_ff @(posedge clk) begin
        if ((state_curr == S_SDT_L1_RD_DATA) & pw_mem_rdata_valid & pw_mem_rdata_ready) begin
            rdata_pte_l1_r <= rdata_pte_l1_sel;
            finish_item_r  <= rdata_finish_item_l1_sel;
        end
        else if ((state_curr == S_SDT_L2_RD_DATA) & pw_mem_rdata_valid & pw_mem_rdata_ready) begin
            finish_item_r  <= rdata_finish_item_l2_sel;
        end
    end

    // Page Walk 结束时给出的 finish 边带信息
    SDPWU_FINISH_t finish_item_d;

    always_comb begin
        finish_item_d                   = '0;
        finish_item_d.sdmq_start_vector = start_item_r.sdmq_start_vector;

        case (state_curr)
            S_SDT_L1_ITEM_CHK: begin
                if (pte_l1_illegal) begin
                    finish_item_d.err = finish_item_r.err;
                end
                else if (pte_l1_hit) begin
                    finish_item_d.tag_item  = finish_item_r.tag_item;
                    finish_item_d.data_item = finish_item_r.data_item;
                end
            end

            S_SDT_L2_ITEM_CHK: begin
                if (pte_l2_illegal) begin
                    finish_item_d.err = finish_item_r.err;
                end
                else begin
                    finish_item_d.tag_item  = finish_item_r.tag_item;
                    finish_item_d.data_item = finish_item_r.data_item;
                end
            end

            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        if (((state_curr == S_SDT_L1_ITEM_CHK) || (state_curr == S_SDT_L2_ITEM_CHK)) &&
            (state_next == S_FINISH)) begin
            finish_item <= finish_item_d;
        end
    end

`ifdef ASSERT_ON
    // [TODO] 断言 sdt_l1_base[PA_WIDTH] 为 1'b0

    // [TODO] 断言 sdt_l1_base[PTE_L1_BYTE_LSB - 1:0] 为 '0

    // [TODO] 断言 sdt_l2_base[PA_WIDTH] 为 1'b0

    // [TODO] 断言 sdt_l1_base[PTE_L2_BYTE_LSB - 1:0] 为 '0

`endif


endmodule

`default_nettype wire
