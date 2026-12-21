`default_nettype none

// 从二级表 256bit 读数据中选出本次实际用到的 PTE_L2

module sdpwu_sdt_l2_rdata_to_pte
import sdecoder_pkg::*;
import sdpwu_pkg::*;
(
    input  logic [PW_RDATA_WIDTH-1:0]           pw_mem_rdata,
    input  logic [PTE_L2_SEL_WIDTH-1:0]         pte_l2_sel,
    output SDPWU_PTE_L2_t                       pte_l2
);

    SDPWU_PTE_L2_t pte_l2_group [PTE_L2_NUM];

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < PTE_L2_NUM; genvar_i++) begin : g_pte_l2
            assign pte_l2_group[genvar_i] =
                pw_mem_rdata[genvar_i*PTE_L2_BIT_WIDTH +: PTE_L2_BIT_WIDTH];
        end
    endgenerate

    sdecoder_mux #(
        .N      (PTE_L2_NUM         ),
        .WIDTH  (PTE_L2_BIT_WIDTH   )
    ) u_mux_pte_l2 (
        .sel    (pte_l2_sel         ),
        .din    (pte_l2_group       ),
        .dout   (pte_l2             )
    );

endmodule

`default_nettype wire
