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
    // 一级表参数
    // =========================================================================

    // 一级表 PTE 的宽度, 目前固定为 128bit (16B)
    // PTE_L1_WIDTH = 128
    localparam PTE_L1_WIDTH = $bits(SDPWU_PTE_L1_t);

    // 一次访存可以拿到的 PTE_L1 的数量
    // PTE_L1_NUM = 256 / 128 = 2
    localparam PTE_L1_NUM = PW_RDATA_WIDTH / PTE_L1_WIDTH;

    // 一级表在访存总线 (通常访存每个 addr 都表示 1-Byte) 上对齐的宽度
    // PTE_L1_BYTE_LSB = $clog2(128 / 8) = 4
    localparam PTE_L1_BYTE_LSB = $clog2(PTE_L1_WIDTH / 8);

    // 用于在一次访存拿到的 PTE_L1 中选出实际用到的 PTE_L1
    // PTE_L1_SEL_WIDTH = $clog2(2) = 1
    localparam PTE_L1_SEL_WIDTH = $clog2(PTE_L1_NUM);

    // =========================================================================
    // 二级表参数
    // =========================================================================

    // 二级表 PTE 的宽度, 目前固定为 64bit (8B)
    // PTE_L2_WIDTH = 64
    localparam PTE_L2_WIDTH = $bits(SDPWU_PTE_L2_t);

    // 一次访存可以拿到的 PTE_L2 的数量
    // PTE_L2_NUM = 256 / 64 = 4
    localparam PTE_L2_NUM = PW_RDATA_WIDTH / PTE_L2_WIDTH;

    // PTE_L2_BYTE_LSB = $clog2(64 / 8) = 3
    localparam PTE_L2_BYTE_LSB = $clog2(PTE_L2_WIDTH / 8);

    // 用于在一次访存拿到的 PTE_L2 中选出实际用到的 PTE_L2
    // PTE_L2_SEL_WIDTH = $clog2(4) = 2
    localparam PTE_L2_SEL_WIDTH = $clog2(PTE_L2_NUM);

    // =========================================================================
    // 一级表/二级表的 PTE
    // =========================================================================

    SDPWU_PTE_L1_t rdata_pte_l1 [PTE_L1_NUM];
    SDPWU_PTE_L2_t rdata_pte_l2 [PTE_L2_NUM];

    SDPWU_PTE_L1_t rdata_pte_l1_r;
    SDPWU_PTE_L2_t rdata_pte_l2_r;

    genvar genvar_i_pte_l1;
    genvar genvar_i_pte_l2;
    generate
        for (genvar_i_pte_l1 = 0; genvar_i_pte_l1 < PTE_L1_NUM; genvar_i_pte_l1++) begin : g_pte_l1
            assign rdata_pte_l1[genvar_i_pte_l1] = pw_mem_rdata[genvar_i_pte_l1*PTE_L1_WIDTH +: PTE_L1_WIDTH];
        end
        for (genvar_i_pte_l2 = 0; genvar_i_pte_l2 < PTE_L2_NUM; genvar_i_pte_l2++) begin : g_pte_l2
            assign rdata_pte_l2[genvar_i_pte_l2] = pw_mem_rdata[genvar_i_pte_l2*PTE_L2_WIDTH +: PTE_L2_WIDTH];
        end
    endgenerate

    // =========================================================================

    SDPWU_START_t start_item_r;

    logic [PW_RDATA_ERR_WIDTH-1:0] pw_mem_rdata_err_r;

    // 一级表条目地址 = {sdt_l1_base[47:4], 4'h0} + PA[46:35] * 16
    wire [PA_WIDTH-1:0] pte_l1_pa =
        {sdt_l1_base[47:4], 4'h0} +
        {32'b0, start_item_r.pa[46:35], 4'h0};

    // 二级表条目地址 = {PTE.SDT_L2_BASE[47:3], 3'h0} + PA[34:30] * 8
    wire [PA_WIDTH-1:0] pte_l2_pa =
        {rdata_pte_l1_r.l2_base, 3'h0} +
        {40'b0, start_item_r.pa[34:30], 3'h0};

    // 地址低位在 32B 读数据里选中本次要用的 PTE
    wire [PTE_L1_SEL_WIDTH-1:0] pte_l1_sel = pte_l1_pa[PTE_L1_BYTE_LSB +: PTE_L1_SEL_WIDTH];
    wire [PTE_L2_SEL_WIDTH-1:0] pte_l2_sel = pte_l2_pa[PTE_L2_BYTE_LSB +: PTE_L2_SEL_WIDTH];

    logic pte_l1_illegal;
    logic pte_l2_illegal;
    logic pte_l1_hit;

    logic [SDMQ_RSP_ERR_WIDTH-1:0] pte_l1_err;
    logic [SDMQ_RSP_ERR_WIDTH-1:0] pte_l2_err;

    wire [PA_UP_WIDTH-1:0] req_up = start_item_r.pa[PA_BASE_LSB +: PA_UP_WIDTH];
    wire [PA_UP_WIDTH:0] pte_l1_seg_end = {1'b0, rdata_pte_l1_r.seg_base} + {1'b0, rdata_pte_l1_r.seg_len};

    always_comb begin
        pte_l1_err = '0;
        pte_l1_err[SDMQ_RSP_ERR_CTRL_BIT]        = pw_mem_rdata_err_r[PW_RDATA_ERR_CTRL_BIT];
        pte_l1_err[SDMQ_RSP_ERR_ECC_BIT]         = pw_mem_rdata_err_r[PW_RDATA_ERR_ECC_BIT];
        pte_l1_err[SDMQ_RSP_ERR_OOB_BIT]         = pw_mem_rdata_err_r[PW_RDATA_ERR_OOB_BIT];
        pte_l1_err[SDMQ_RSP_ERR_PTE_INVALID_BIT] =
            (rdata_pte_l1_r.valid != 1'b1) & (pw_mem_rdata_err_r == '0);

        pte_l2_err = '0;
        pte_l2_err[SDMQ_RSP_ERR_CTRL_BIT]        = pw_mem_rdata_err_r[PW_RDATA_ERR_CTRL_BIT];
        pte_l2_err[SDMQ_RSP_ERR_ECC_BIT]         = pw_mem_rdata_err_r[PW_RDATA_ERR_ECC_BIT];
        pte_l2_err[SDMQ_RSP_ERR_OOB_BIT]         = pw_mem_rdata_err_r[PW_RDATA_ERR_OOB_BIT];
        pte_l2_err[SDMQ_RSP_ERR_PTE_INVALID_BIT] =
            (rdata_pte_l2_r.valid != 1'b1) & (pw_mem_rdata_err_r == '0);
    end

    // 读错误 (含上游给出的访存越界) / PTE 无效 都算 PTE 结果非法
    assign pte_l1_illegal = |pte_l1_err;
    assign pte_l2_illegal = |pte_l2_err;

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
                // 二级表查完, 无论页式命中还是非法都结束 Page Walk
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
            S_SDT_L1_RD_ADDR: pw_mem_raddr = pte_l1_pa;
            S_SDT_L2_RD_ADDR: pw_mem_raddr = pte_l2_pa;
            default:          pw_mem_raddr = '0;
        endcase
    end

    // 锁存 start 请求与读到的 PTE / 读错误
    always_ff @(posedge clk) begin
        if (start_valid & start_ready) begin
            start_item_r <= start_item;
        end
    end

    always_ff @(posedge clk) begin
        if ((state_curr == S_SDT_L1_RD_DATA) & pw_mem_rdata_valid & pw_mem_rdata_ready) begin
            rdata_pte_l1_r     <= rdata_pte_l1[pte_l1_sel];
            pw_mem_rdata_err_r <= pw_mem_rdata_err;
        end
        else if ((state_curr == S_SDT_L2_RD_DATA) & pw_mem_rdata_valid & pw_mem_rdata_ready) begin
            rdata_pte_l2_r     <= rdata_pte_l2[pte_l2_sel];
            pw_mem_rdata_err_r <= pw_mem_rdata_err;
        end
    end

    // Page Walk 结束时给出的 finish 边带
    SDPWU_FINISH_t finish_item_d;

    always_comb begin
        finish_item_d                   = '0;
        finish_item_d.sdmq_start_vector = start_item_r.sdmq_start_vector;

        case (state_curr)
            S_SDT_L1_ITEM_CHK: begin
                if (pte_l1_illegal) begin
                    finish_item_d.err = pte_l1_err;
                end
                else if (pte_l1_hit) begin
                    finish_item_d.tag_item.pa_base = {start_item_r.pa[PA_WIDTH-1:PA_HIGH_LSB],
                                                      rdata_pte_l1_r.seg_base};
                    finish_item_d.tag_item.pa_up   = pte_l1_seg_end[PA_UP_WIDTH-1:0];
                    finish_item_d.data_item.eid          = rdata_pte_l1_r.eid;
                    finish_item_d.data_item.handle_id    = rdata_pte_l1_r.handle_id;
                    finish_item_d.data_item.handle_value = rdata_pte_l1_r.handle_value;
                    finish_item_d.data_item.s_pfn        = rdata_pte_l1_r.s_pfn;
                end
            end

            S_SDT_L2_ITEM_CHK: begin
                if (pte_l2_illegal) begin
                    finish_item_d.err = pte_l2_err;
                end
                else begin
                    finish_item_d.tag_item.pa_base = start_item_r.pa[PA_WIDTH-1:PA_BASE_LSB];
                    finish_item_d.tag_item.pa_up   = req_up;
                    finish_item_d.data_item.eid          = rdata_pte_l2_r.eid;
                    finish_item_d.data_item.handle_id    = rdata_pte_l2_r.handle_id;
                    finish_item_d.data_item.handle_value = rdata_pte_l2_r.handle_value;
                    finish_item_d.data_item.s_pfn        = rdata_pte_l2_r.s_pfn;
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

    // [TODO] 断言 sdt_l1_base[max(PTE_L1_BYTE_LSB, PTE_L2_BYTE_LSB) - 1:0] 为 '0


`endif


endmodule

`default_nettype wire
