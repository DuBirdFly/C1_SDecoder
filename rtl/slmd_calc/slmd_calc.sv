`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SLMD 计算与输出缓存
//   - 输入用 SDTLB 的 req/tag/data item
//   - 用 PA、PA_Base、S_PFN 计算 SLA
//   - FIFO_DEPTH > 0: 输出端带浅 FIFO (FIFO_DEPTH 项存储 + 1 项输出寄存)
//       用于缓存在途、响应端暂时取不走的数据; almost_full 供顶层反压请求
//   - FIFO_DEPTH == 0: 只保留 1 项输出寄存 (SDMQ 响应通路)

module slmd_calc
import sdecoder_pkg::*;
#(
    parameter FIFO_DEPTH = 0
)(
    input  logic                                clk,
    input  logic                                rst_n,

    input  logic                                in_valid,
    output logic                                in_ready,
    output logic                                almost_full,
    input  SDTLB_REQ_ITEM_t                     in_req_item,
    input  SDTLB_TAG_ITEM_t                     in_tag_item,
    input  SDTLB_DATA_ITEM_t                    in_data_item,
    input  logic [SDMQ_RSP_ERR_WIDTH-1:0]       in_err,
    input  logic                                in_flushed,

    output logic                                out_valid,
    input  logic                                out_ready,
    output SDTLB_REQ_ITEM_t                     out_req_item,
    output SDTLB_TAG_ITEM_t                     out_tag_item,
    output SDTLB_DATA_ITEM_t                    out_data_item,
    output logic [SLA_WIDTH-1:0]                out_sla,
    output logic [SDMQ_RSP_ERR_WIDTH-1:0]       out_err,
    output logic                                out_flushed
);

    typedef struct packed {
        SDTLB_REQ_ITEM_t                req_item;
        SDTLB_TAG_ITEM_t                tag_item;
        SDTLB_DATA_ITEM_t               data_item;
        logic [SLA_WIDTH-1:0]           sla;
        logic [SDMQ_RSP_ERR_WIDTH-1:0]  err;
        logic                           flushed;
    } SLMD_CALC_ITEM_t;

    localparam FIFO_PTR_WIDTH   = (FIFO_DEPTH > 1) ? $clog2(FIFO_DEPTH) : 1;
    localparam FIFO_COUNT_WIDTH = (FIFO_DEPTH > 0) ? $clog2(FIFO_DEPTH + 2) : 1;
    localparam FIFO_MEM_DEPTH   = (FIFO_DEPTH > 0) ? FIFO_DEPTH : 1;

    SLMD_CALC_ITEM_t                in_item;
    SLMD_CALC_ITEM_t                out_item_q;
    SLMD_CALC_ITEM_t                fifo_mem [FIFO_MEM_DEPTH];
    logic                           out_valid_q;

    wire [S_PFN_WIDTH-1:0]          sla_base;
    wire [SLA_WIDTH-1:0]            sla;

    // SLA[52:30] = S_PFN[52:30] + (PA[34:30] - PA_Base[34:30])
    // SLA[29:0]  = PA[29:0]
    assign sla_base = in_data_item.s_pfn + in_req_item.pa[PA_BASE_LSB +: PA_UP_WIDTH] - in_tag_item.pa_base[PA_UP_WIDTH-1:0];
    assign sla      = {sla_base, in_req_item.pa[PA_BASE_LSB-1:0]};

    always_comb begin
        in_item.req_item  = in_req_item;
        in_item.tag_item  = in_tag_item;
        in_item.data_item = in_data_item;
        in_item.sla       = sla;
        in_item.err       = in_err;
        in_item.flushed   = in_flushed;
    end

    assign out_valid      = out_valid_q;
    assign out_req_item   = out_item_q.req_item;
    assign out_tag_item   = out_item_q.tag_item;
    assign out_data_item  = out_item_q.data_item;
    assign out_sla        = out_item_q.sla;
    assign out_err        = out_item_q.err;
    assign out_flushed    = out_item_q.flushed;

    generate
        if (FIFO_DEPTH == 0) begin : g_no_fifo
            // 只有 1 项输出寄存: 输入握手当拍写入, 下一拍输出
            assign in_ready    = ~out_valid_q | out_ready;
            assign almost_full = 1'b0;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    out_valid_q <= 1'b0;
                end
                else if (in_valid && in_ready) begin
                    out_valid_q <= 1'b1;
                end
                else if (out_ready) begin
                    out_valid_q <= 1'b0;
                end
            end

            always_ff @(posedge clk) begin
                if (in_valid && in_ready) begin
                    out_item_q <= in_item;
                end
            end
        end
        else begin : g_fifo
            // 浅 FIFO: FIFO_DEPTH 项存储 + 1 项输出寄存
            // 写入 FIFO 后下一拍搬到输出寄存, 无阻塞时从输入到输出固定 2 拍
            logic [FIFO_PTR_WIDTH-1:0]      wr_ptr;
            logic [FIFO_PTR_WIDTH-1:0]      rd_ptr;
            logic [FIFO_COUNT_WIDTH-1:0]    fifo_count;
            logic [FIFO_COUNT_WIDTH-1:0]    occupancy;
            logic                           read_en;
            logic                           write_en;

            assign occupancy   = fifo_count + out_valid_q;
            assign almost_full = (occupancy >= FIFO_DEPTH);
            assign read_en     = (~out_valid_q | out_ready) && (fifo_count != '0);
            assign in_ready    = (fifo_count < FIFO_DEPTH);
            assign write_en    = in_valid && in_ready;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    wr_ptr     <= '0;
                    rd_ptr     <= '0;
                    fifo_count <= '0;
                end
                else begin
                    if (write_en) begin
                        wr_ptr <= (wr_ptr == FIFO_DEPTH - 1) ? '0 : wr_ptr + 1'b1;
                    end
                    if (read_en) begin
                        rd_ptr <= (rd_ptr == FIFO_DEPTH - 1) ? '0 : rd_ptr + 1'b1;
                    end
                    fifo_count <= fifo_count + write_en - read_en;
                end
            end

            always_ff @(posedge clk) begin
                if (write_en) begin
                    fifo_mem[wr_ptr] <= in_item;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    out_valid_q <= 1'b0;
                end
                else if (read_en) begin
                    out_valid_q <= 1'b1;
                end
                else if (out_ready) begin
                    out_valid_q <= 1'b0;
                end
            end

            always_ff @(posedge clk) begin
                if (read_en) begin
                    out_item_q <= fifo_mem[rd_ptr];
                end
            end
        end
    endgenerate

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    `assert_clk(a_out_valid_hold,
                ((out_valid & !out_ready) |=> out_valid))
    `assert_clk(a_out_item_stable,
                ((out_valid & !out_ready) |=>
                 $stable({out_req_item, out_tag_item, out_data_item,
                          out_sla, out_err, out_flushed})))
`endif

endmodule

`default_nettype wire
