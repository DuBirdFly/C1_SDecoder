`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SDPWU: 单个 Page Walk 子状态机 (见设计方案 "SDPWU" 一节)
//   一次处理一个未命中请求, 最多访存 2 次: 先读一级表, 段式命中就结束; 否则再读二级表
//
//   IDLE -> START -> L1_RD_ADDR -> L1_RD_DATA -> L1_CHK
//        -> L2_RD_ADDR -> L2_RD_DATA -> L2_CHK -> FINISH -> IDLE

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
    output logic                                pw_start_valid,
    input  logic                                pw_start_ready,
    input  SDPWU_START_t                        pw_start_item,

    // finish 握手
    input  logic                                pw_finish_ready,
    output logic                                pw_finish_valid,
    output SDPWU_FINISH_t                       pw_finish_item
);

    SDPWU_START_t pw_start_item_r;

    wire [PA_WIDTH-1:0]         pte_l1_pa;
    wire [PTE_L1_SEL_WIDTH-1:0] pte_l1_sel;
    wire [PA_WIDTH-1:0]         pte_l2_pa;
    wire [PTE_L2_SEL_WIDTH-1:0] pte_l2_sel;

    logic [PW_RDATA_WIDTH-1:0]     pw_mem_rdata_l1_r;
    logic [PW_RDATA_ERR_WIDTH-1:0] pw_mem_rdata_l1_err_r;

    logic [PW_RDATA_WIDTH-1:0]     pw_mem_rdata_l2_r;
    logic [PW_RDATA_ERR_WIDTH-1:0] pw_mem_rdata_l2_err_r;

    SDPWU_PTE_L1_t pte_l1;
    SDPWU_PTE_L2_t pte_l2;

    SDPWU_FINISH_t pw_finish_item_l1;
    SDPWU_FINISH_t pw_finish_item_l2;

    wire pte_l1_illegal;
    wire pte_l1_hit;
    wire pte_l1_match;
    wire pte_l1_match_high_equal;
    wire pte_l1_match_low_range;

    wire [PA_WIDTH-1:0] sdt_l2_base;

    assign pte_l1_illegal = |pw_finish_item_l1.err;

    assign sdt_l2_base = {pte_l1.l2_base, {PTE_L2_BYTE_LSB{1'b0}}};

    sdpwu_sdt_l1_pte_pa u_sdt_l1_pte_pa (
        .sdt_l1_base        (sdt_l1_base        ),
        .pw_start_pa        (pw_start_item_r.pa ),
        .pte_l1_pa          (pte_l1_pa          ),
        .pte_l1_sel         (pte_l1_sel         )
    );

    sdpwu_sdt_l2_pte_pa u_sdt_l2_pte_pa (
        .sdt_l2_base        (sdt_l2_base        ),
        .pw_start_pa        (pw_start_item_r.pa ),
        .pte_l2_pa          (pte_l2_pa          ),
        .pte_l2_sel         (pte_l2_sel         )
    );

    sdpwu_sdt_l1_rdata_to_pte u_sdt_l1_rdata_to_pte (
        .pw_mem_rdata       (pw_mem_rdata_l1_r    ),
        .pte_l1_sel         (pte_l1_sel           ),
        .pte_l1             (pte_l1               )
    );

    sdpwu_sdt_l1_pte_to_pw_finish_item u_sdt_l1_pte_to_pw_finish_item (
        .pte_l1             (pte_l1               ),
        .pw_mem_rdata_err   (pw_mem_rdata_l1_err_r),
        .pw_start_item      (pw_start_item_r      ),
        .pw_finish_item     (pw_finish_item_l1    )
    );

    sdpwu_sdt_l2_rdata_to_pte u_sdt_l2_rdata_to_pte (
        .pw_mem_rdata       (pw_mem_rdata_l2_r    ),
        .pte_l2_sel         (pte_l2_sel           ),
        .pte_l2             (pte_l2               )
    );

    sdpwu_sdt_l2_pte_to_pw_finish_item u_sdt_l2_pte_to_pw_finish_item (
        .pte_l2             (pte_l2               ),
        .pw_mem_rdata_err   (pw_mem_rdata_l2_err_r),
        .pw_start_item      (pw_start_item_r      ),
        .pw_finish_item     (pw_finish_item_l2    )
    );

    sdecoder_pa_match_high_equal u_pte_l1_match_high_equal (
        .pa_base (pw_finish_item_l1.tag_item.pa_base),
        .pa      (pw_start_item_r.pa),
        .match   (pte_l1_match_high_equal)
    );

    sdecoder_pa_match_low_range u_pte_l1_match_low_range (
        .pa_base (pw_finish_item_l1.tag_item.pa_base),
        .pa_up   (pw_finish_item_l1.tag_item.pa_up  ),
        .pa      (pw_start_item_r.pa),
        .match   (pte_l1_match_low_range)
    );

    assign pte_l1_match = pte_l1_match_high_equal & pte_l1_match_low_range;

    assign pte_l1_hit =
        (pte_l1.valid == 1'b1) &
        (pte_l1.type_bit == 1'b1) &
        pte_l1_match;

    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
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
                if (pw_start_valid & pw_start_ready) begin
                    state_next = S_START;
                end
                else begin
                    state_next = S_IDLE;
                end
            end
            S_START: begin
                state_next = S_SDT_L1_RD_ADDR;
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
                if (pw_finish_valid & pw_finish_ready) begin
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

    assign pw_start_valid       = (state_curr == S_IDLE);
    assign pw_finish_valid      = (state_curr == S_FINISH);
    assign pw_mem_raddr_id      = PWU_ID;
    assign pw_mem_raddr_valid   = (state_curr == S_SDT_L1_RD_ADDR) |
                                  (state_curr == S_SDT_L2_RD_ADDR);

    // [INFO] 如果 pw_mem_rdata_valid 能做到在 pw_mem_raddr 握手后才发出,
    //        且确实能做到根据 PWU_ID 进行匹配, 则 pw_mem_rdata_ready 可以
    //        置为恒 1 (或是在例化时悬空 pw_mem_rdata_ready 信号)
    assign pw_mem_rdata_ready   = ((state_curr == S_SDT_L1_RD_DATA) |
                                   (state_curr == S_SDT_L2_RD_DATA)) &
                                  (pw_mem_rdata_id == PWU_ID);

    always_ff @(posedge clk) begin
        if (state_curr == S_START) begin
            pw_mem_raddr <= pte_l1_pa;
        end
        else if (state_curr == S_SDT_L1_ITEM_CHK) begin
            pw_mem_raddr <= pte_l2_pa;
        end
    end

    always_ff @(posedge clk) begin
        if (pw_start_valid & pw_start_ready) begin
            pw_start_item_r <= pw_start_item;
        end
    end

    always_ff @(posedge clk) begin
        if (pw_mem_rdata_valid & pw_mem_rdata_ready) begin
            if (state_curr == S_SDT_L1_RD_DATA) begin
                pw_mem_rdata_l1_r     <= pw_mem_rdata;
                pw_mem_rdata_l1_err_r <= pw_mem_rdata_err;
            end
            else if (state_curr == S_SDT_L2_RD_DATA) begin
                pw_mem_rdata_l2_r     <= pw_mem_rdata;
                pw_mem_rdata_l2_err_r <= pw_mem_rdata_err;
            end
        end
    end

    // 注: pw_finish_item.err 只要有任意 1 位为 1, 则除 err 和 sdpwu_start_item 外的字段都不可信
    always_ff @(posedge clk) begin
        if (state_curr == S_SDT_L1_ITEM_CHK && state_next == S_FINISH) begin
            pw_finish_item <= pw_finish_item_l1;
        end
        else if (state_curr == S_SDT_L2_ITEM_CHK && state_next == S_FINISH) begin
            pw_finish_item <= pw_finish_item_l2;
        end
    end

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN

    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // start: valid 拉高后到握手前不撤销; 荷载由 SDMQ 作为 ready 方给出, 允许中途变化
    `assert_clk(a_pw_start_valid_hold,
                ((pw_start_valid & !pw_start_ready) |=> pw_start_valid))

    // 访存读地址: valid 拉高后到握手前不撤销, 地址保持不变
    `assert_clk(a_pw_mem_raddr_valid_hold,
                ((pw_mem_raddr_valid & !pw_mem_raddr_ready) |=> pw_mem_raddr_valid))
    `assert_clk(a_pw_mem_raddr_stable,
                ((pw_mem_raddr_valid & !pw_mem_raddr_ready) |=> $stable(pw_mem_raddr)))
    `assert_clk(a_pw_mem_raddr_id,
                (pw_mem_raddr_valid |-> (pw_mem_raddr_id == PWU_ID)))

    // finish: valid 拉高后到握手前不撤销, 荷载保持不变
    `assert_clk(a_pw_finish_valid_hold,
                ((pw_finish_valid & !pw_finish_ready) |=> pw_finish_valid))
    `assert_clk(a_pw_finish_item_stable,
                ((pw_finish_valid & !pw_finish_ready) |=> $stable(pw_finish_item)))

    // 读数据 valid 只在 id 匹配时拉高
    `assert_clk(a_pw_mem_rdata_valid_id,
                (pw_mem_rdata_valid |-> (pw_mem_rdata_id == PWU_ID)))

    // 访存读地址 ready 只能在读地址状态拉高
    `assert_clk(a_pw_mem_raddr_ready_only_rd_addr,
                (pw_mem_raddr_ready |->
                 ((state_curr == S_SDT_L1_RD_ADDR) || (state_curr == S_SDT_L2_RD_ADDR))))

    // 访存读数据 valid 只能在读数据状态拉高
    `assert_clk(a_pw_mem_rdata_valid_only_rd_data,
                (pw_mem_rdata_valid |->
                 ((state_curr == S_SDT_L1_RD_DATA) || (state_curr == S_SDT_L2_RD_DATA))))

    // =====================================================================
    // 页表基地址约束
    // =====================================================================
    // SDecoder 只处理 Mem 空间 (PA[47] = 0)
    `assert_clk(a_sdt_l1_base_msb_zero,
                (!sdt_l1_base[PA_WIDTH-1]))
    `assert_clk(a_sdt_l1_base_aligned,
                (sdt_l1_base[PTE_L1_BYTE_LSB-1:0] == '0))

    // 只在真正去读二级表时检查二级表基地址, 避免一级表无效时 PTE 字段为无关值
    `assert_clk(a_sdt_l2_base_msb_zero,
                (((state_curr == S_SDT_L1_ITEM_CHK) && (state_next == S_SDT_L2_RD_ADDR))
                 |-> (!sdt_l2_base[PA_WIDTH-1])))
    `assert_clk(a_sdt_l2_base_aligned,
                (((state_curr == S_SDT_L1_ITEM_CHK) && (state_next == S_SDT_L2_RD_ADDR))
                 |-> (sdt_l2_base[PTE_L2_BYTE_LSB-1:0] == '0)))

`endif


endmodule

`default_nettype wire
