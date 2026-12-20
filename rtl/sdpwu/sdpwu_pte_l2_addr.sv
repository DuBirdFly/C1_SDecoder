`default_nettype none

// 注: 例化时需要断言 sdt_l2_base[PTE_L2_BYTE_LSB-1:0] 为 '0

module sdpwu_pte_l2_addr
import sdecoder_pkg::*;
import sdpwu_pkg::*;
(
    // 二级表基地址
    input  logic [PA_WIDTH-1:0]                 sdt_l2_base,

    // 请求让 SDecoder 做代换的 PA 值
    input  logic [PA_WIDTH-1:0]                 pw_start_pa,

    // 二级表表项在内存中的物理地址
    output logic [PA_WIDTH-1:0]                 pte_l2_addr,

    // 一次访存会拿回来 PTE_L2_NUM 个 PTE, 该值表示实际的 PTE
    output logic [PTE_L2_SEL_WIDTH-1:0]         pte_l2_sel
);

    // 二级表条目地址 = sdt_l2_base + PA[34:30] * 8
    assign pte_l2_addr =
        sdt_l2_base +
        {pw_start_pa[PA_BASE_LSB +: PA_UP_WIDTH], {PTE_L2_BYTE_LSB{1'b0}}};

    assign pte_l2_sel = pte_l2_addr[PTE_L2_BYTE_LSB +: PTE_L2_SEL_WIDTH];

endmodule

`default_nettype wire
