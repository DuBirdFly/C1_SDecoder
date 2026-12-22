`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`include "sdior_pkg.svh"
`default_nettype none

module sdior
import sdecoder_pkg::*;
import sdior_pkg::*;
(
    input  logic                            clk,
    input  logic                            rst_n,

    // 读/写寄存器
    input  logic                            ior_en,
    input  logic                            ior_write,
    input  logic [SDIOR_ADDR_WIDTH-1:0]     ior_waddr,
    input  logic [SDIOR_DATA_WIDTH-1:0]     ior_wdata,
    input  logic [SDIOR_ADDR_WIDTH-1:0]     ior_raddr,
    output logic [SDIOR_DATA_WIDTH-1:0]     ior_rdata,

    // IOR::SDecoder_PTBR.sdt_l1_base: 一级表基地址
    output logic [PA_WIDTH-1:0]             sdt_l1_base,

    // IOR::SDecoder_IA.trigger: 刷新所有代换关系 (仅 1 拍)
    // IOR::SDecoder_IS.trigger: 刷新指定类型的代换关系 (仅 1 拍)
    output logic                            flush_en,
    output logic                            flush_all,
    output logic                            flush_sel,
    output logic [PA_BASE_WIDTH-1:0]        flush_sel_pa
);

    wire wr_ia   = ior_en && ior_write && (ior_waddr == ADDR_SDECODER_IA);
    wire wr_is   = ior_en && ior_write && (ior_waddr == ADDR_SDECODER_IS);
    wire wr_ptbr = ior_en && ior_write && (ior_waddr == ADDR_SDECODER_PTBR);

    assign flush_en     = wr_ia | wr_is;
    assign flush_all    = wr_ia;
    assign flush_sel    = wr_is;
    assign flush_sel_pa = ior_wdata[PA_BASE_WIDTH-1:0];

    // SDecoder_IS: 写即触发置无效, 同时把 INV_SEL_PA[47:30] 存下来 (可读回)
    logic [PA_BASE_WIDTH-1:0] flush_sel_pa_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            flush_sel_pa_q <= '0;
        end
        else if (wr_is) begin
            flush_sel_pa_q <= ior_wdata[SDIOR_IS_PA_LSB +: PA_BASE_WIDTH];
        end
    end

    // SDecoder_PTBR (RW): 字段 SDT_L1_BASE[47:4] 在寄存器字的 [47:4], 低 4 位恒 0
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sdt_l1_base <= '0;
        end
        else if (wr_ptbr) begin
            sdt_l1_base <= {ior_wdata[PA_WIDTH-1:SDIOR_PTBR_LSB], {SDIOR_PTBR_LSB{1'b0}}};
        end
    end

    always_comb begin
        case (ior_raddr)
            ADDR_SDECODER_PTBR:
                ior_rdata = {{(SDIOR_DATA_WIDTH-PA_WIDTH){1'b0}}, sdt_l1_base};
            ADDR_SDECODER_IS:
                ior_rdata = {{(SDIOR_DATA_WIDTH-PA_BASE_WIDTH){1'b0}}, flush_sel_pa_q};
            default:
                ior_rdata = '0;
        endcase
    end

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // 只定义了 0/1/2 三个寄存器, 写别的地址是软件错误 (读未定义地址读回 0, 不报错)
    `assert_clk(a_ior_waddr_known, ((ior_en && ior_write) |-> (ior_waddr <= ADDR_SDECODER_PTBR)))
    // SDecoder 只处理 Mem 空间 (PA[47] = 1 是 IO 空间):
    // 写 SDecoder_PTBR / 触发 SDecoder_IS 时该位都必须为 0
    `assert_clk(a_ptbr47_zero, (wr_ptbr |-> !ior_wdata[PA_WIDTH-1]))
    // SDecoder_IS 的字段 INV_SEL_PA 只有 PA[47:30], 最高位 (寄存器字 bit 17) 就是 PA[47]
    `assert_clk(a_is_pa47_zero, (wr_is |-> !ior_wdata[PA_BASE_WIDTH-1]))
`endif

endmodule

`default_nettype wire
