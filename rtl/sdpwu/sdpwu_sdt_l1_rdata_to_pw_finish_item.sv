`default_nettype none

// 将一级表 256bit 读数据转换为每个 PTE_L1 对应的 SDPWU_FINISH_t 候选

module sdpwu_sdt_l1_rdata_to_pw_finish_item
import sdecoder_pkg::*;
import sdpwu_pkg::*;
(
    input  logic [PW_RDATA_WIDTH-1:0]           pw_mem_rdata,
    input  logic [PW_RDATA_ERR_WIDTH-1:0]       pw_mem_rdata_err,

    input  SDPWU_START_t                        pw_start_item,
    output SDPWU_FINISH_t                       pw_finish_item [PTE_L1_NUM]
);

    SDPWU_PTE_L1_t rdata_pte_l1 [PTE_L1_NUM];

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < PTE_L1_NUM; genvar_i++) begin : g_pte_l1
            assign rdata_pte_l1[genvar_i] = pw_mem_rdata[genvar_i*PTE_L1_BIT_WIDTH +: PTE_L1_BIT_WIDTH];

            always_comb begin
                pw_finish_item[genvar_i] = '0;
                pw_finish_item[genvar_i].sdmq_start_vector = pw_start_item.sdmq_start_vector;

                pw_finish_item[genvar_i].err[PW_FINISH_ERR_BIT_CTRL]        = pw_mem_rdata_err[PW_RDATA_ERR_BIT_CTRL];
                pw_finish_item[genvar_i].err[PW_FINISH_ERR_BIT_ECC]         = pw_mem_rdata_err[PW_RDATA_ERR_BIT_ECC];
                pw_finish_item[genvar_i].err[PW_FINISH_ERR_BIT_OOB]         = pw_mem_rdata_err[PW_RDATA_ERR_BIT_OOB];
                pw_finish_item[genvar_i].err[PW_FINISH_ERR_BIT_PTE_INVALID] = (rdata_pte_l1[genvar_i].valid != 1'b1);

                pw_finish_item[genvar_i].tag_item.pa_base = {
                    pw_start_item.pa[PA_WIDTH-1:PA_HIGH_LSB],
                    rdata_pte_l1[genvar_i].seg_base
                };
                pw_finish_item[genvar_i].tag_item.pa_up =
                    rdata_pte_l1[genvar_i].seg_base + rdata_pte_l1[genvar_i].seg_len;

                pw_finish_item[genvar_i].data_item.eid          = rdata_pte_l1[genvar_i].eid;
                pw_finish_item[genvar_i].data_item.handle_id    = rdata_pte_l1[genvar_i].handle_id;
                pw_finish_item[genvar_i].data_item.handle_value = rdata_pte_l1[genvar_i].handle_value;
                pw_finish_item[genvar_i].data_item.s_pfn        = rdata_pte_l1[genvar_i].s_pfn;
            end
        end
    endgenerate

endmodule

`default_nettype wire
