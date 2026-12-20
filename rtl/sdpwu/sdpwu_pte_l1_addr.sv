`default_nettype none

// 注: 例化时需要断言 sdt_l1_base[PTE_L1_BYTE_LSB-1:0] 为 '0

module sdpwu_pte_l1_addr
import sdecoder_pkg::*;
import sdpwu_pkg::*;
(
    // 一级表基地址
    input  logic [PA_WIDTH-1:0]                 sdt_l1_base,

    // 请求让 SDecoder 做代换的 PA 值
    input  logic [PA_WIDTH-1:0]                 pw_start_pa,

    // 一级表表项在内存中的物理地址
    output logic [PA_WIDTH-1:0]                 pte_l1_addr,

    // 一次访存会拿回来 PTE_L1_NUM 个 PTE, 该值表示实际的 PTE
    output logic [PTE_L1_SEL_WIDTH-1:0]         pte_l1_sel
);

    // 一级表条目地址 = sdt_l1_base + PA[46:35] * 16
    assign pte_l1_addr =
        sdt_l1_base +
        {pw_start_pa[PA_WIDTH-2:PA_HIGH_LSB], {PTE_L1_BYTE_LSB{1'b0}}};

    assign pte_l1_sel = pte_l1_addr[PTE_L1_BYTE_LSB +: PTE_L1_SEL_WIDTH];

endmodule

`default_nettype wire
