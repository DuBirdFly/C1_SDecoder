`default_nettype none

// 从一级表 256bit 读数据中选出本次实际用到的 PTE_L1

module sdpwu_sdt_l1_rdata_to_pte
import sdecoder_pkg::*;
import sdpwu_pkg::*;
(
    input  logic [PW_RDATA_WIDTH-1:0]           pw_mem_rdata,
    input  logic [PTE_L1_SEL_WIDTH-1:0]         pte_l1_sel,
    output SDPWU_PTE_L1_t                       pte_l1
);

    SDPWU_PTE_L1_t pte_l1_group [PTE_L1_NUM];

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < PTE_L1_NUM; genvar_i++) begin : g_pte_l1
            assign pte_l1_group[genvar_i] =
                pw_mem_rdata[genvar_i*PTE_L1_BIT_WIDTH +: PTE_L1_BIT_WIDTH];
        end
    endgenerate

    sdecoder_mux #(
        .N      (PTE_L1_NUM         ),
        .WIDTH  (PTE_L1_BIT_WIDTH   )
    ) u_mux_pte_l1 (
        .sel    (pte_l1_sel         ),
        .din    (pte_l1_group       ),
        .dout   (pte_l1             )
    );

endmodule

`default_nettype wire
