`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SLMD 计算与输出流水
//   - 用 PA、PA_Base、S_PFN 计算 SLA
//   - 把响应字段拼成 SLMD, 经过 PIPE_STAGES 级弹性流水后输出
//   - PIPE_STAGES 级流水同时提供 PIPE_STAGES 个在途容量, 调用方用 in_ready 反压

module slmd_calc
import sdecoder_pkg::*;
#(
    parameter PIPE_STAGES = 1
)(
    input  logic                                clk,
    input  logic                                rst_n,

    input  logic                                in_valid,
    output logic                                in_ready,
    input  logic [REQ_ID_WIDTH-1:0]             in_id,
    input  logic [PA_WIDTH-1:0]                 in_pa,
    input  logic [PA_BASE_WIDTH-1:0]            in_pa_base,
    input  logic [EID_WIDTH-1:0]                in_eid,
    input  logic [HANDLE_ID_WIDTH-1:0]          in_handle_id,
    input  logic [HANDLE_VALUE_WIDTH-1:0]       in_handle_value,
    input  logic [S_PFN_WIDTH-1:0]              in_s_pfn,
    input  logic [SDMQ_RSP_ERR_WIDTH-1:0]       in_err,
    input  logic                                in_flushed,

    output logic                                out_valid,
    input  logic                                out_ready,
    output logic [REQ_ID_WIDTH-1:0]             out_id,
    output logic [EID_WIDTH-1:0]                out_eid,
    output logic [HANDLE_ID_WIDTH-1:0]          out_handle_id,
    output logic [HANDLE_VALUE_WIDTH-1:0]       out_handle_value,
    output logic [SLA_WIDTH-1:0]                out_sla,
    output logic [SDMQ_RSP_ERR_WIDTH-1:0]       out_err,
    output logic                                out_flushed
);

    typedef struct packed {
        logic [REQ_ID_WIDTH-1:0]        id;
        logic [EID_WIDTH-1:0]           eid;
        logic [HANDLE_ID_WIDTH-1:0]     handle_id;
        logic [HANDLE_VALUE_WIDTH-1:0]  handle_value;
        logic [SLA_WIDTH-1:0]           sla;
        logic [SDMQ_RSP_ERR_WIDTH-1:0]  err;
        logic                           flushed;
    } SLMD_CALC_ITEM_t;

    SLMD_CALC_ITEM_t                in_item;
    SLMD_CALC_ITEM_t                pipe_item [PIPE_STAGES];
    logic [PIPE_STAGES-1:0]         pipe_valid;
    logic [PIPE_STAGES-1:0]         pipe_ready;

    wire [S_PFN_WIDTH-1:0]          sla_base;
    wire [SLA_WIDTH-1:0]            sla;

    // SLA[52:30] = S_PFN[52:30] + (PA[34:30] - PA_Base[34:30])
    // SLA[29:0]  = PA[29:0]
    assign sla_base = in_s_pfn + in_pa[PA_BASE_LSB +: PA_UP_WIDTH] - in_pa_base[PA_UP_WIDTH-1:0];
    assign sla      = {sla_base, in_pa[PA_BASE_LSB-1:0]};

    always_comb begin
        in_item.id           = in_id;
        in_item.eid          = in_eid;
        in_item.handle_id    = in_handle_id;
        in_item.handle_value = in_handle_value;
        in_item.sla          = sla;
        in_item.err          = in_err;
        in_item.flushed      = in_flushed;
    end

    // 弹性流水: 从输出端向输入端逐级给出 ready
    assign pipe_ready[PIPE_STAGES-1] = ~pipe_valid[PIPE_STAGES-1] | out_ready;
    for (genvar genvar_i = 0; genvar_i < PIPE_STAGES - 1; genvar_i++) begin : g_ready
        assign pipe_ready[genvar_i] = ~pipe_valid[genvar_i] | pipe_ready[genvar_i+1];
    end

    assign in_ready = pipe_ready[0];

    assign out_valid      = pipe_valid[PIPE_STAGES-1];
    assign out_id         = pipe_item[PIPE_STAGES-1].id;
    assign out_eid        = pipe_item[PIPE_STAGES-1].eid;
    assign out_handle_id  = pipe_item[PIPE_STAGES-1].handle_id;
    assign out_handle_value = pipe_item[PIPE_STAGES-1].handle_value;
    assign out_sla        = pipe_item[PIPE_STAGES-1].sla;
    assign out_err        = pipe_item[PIPE_STAGES-1].err;
    assign out_flushed    = pipe_item[PIPE_STAGES-1].flushed;

    for (genvar genvar_i = 0; genvar_i < PIPE_STAGES; genvar_i++) begin : g_pipe
        if (genvar_i == 0) begin : g_first
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pipe_valid[genvar_i] <= 1'b0;
                end
                else if (pipe_ready[genvar_i]) begin
                    pipe_valid[genvar_i] <= in_valid;
                end
            end

            always_ff @(posedge clk) begin
                if (pipe_ready[genvar_i] && in_valid) begin
                    pipe_item[genvar_i] <= in_item;
                end
            end
        end
        else begin : g_next
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pipe_valid[genvar_i] <= 1'b0;
                end
                else if (pipe_ready[genvar_i]) begin
                    pipe_valid[genvar_i] <= pipe_valid[genvar_i-1];
                end
            end

            always_ff @(posedge clk) begin
                if (pipe_ready[genvar_i] && pipe_valid[genvar_i-1]) begin
                    pipe_item[genvar_i] <= pipe_item[genvar_i-1];
                end
            end
        end
    end

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    `assert_clk(a_out_valid_hold,
                ((out_valid & !out_ready) |=> out_valid))
    `assert_clk(a_out_item_stable,
                ((out_valid & !out_ready) |=>
                 $stable({out_id, out_eid, out_handle_id, out_handle_value,
                          out_sla, out_err, out_flushed})))
`endif

endmodule

`default_nettype wire
