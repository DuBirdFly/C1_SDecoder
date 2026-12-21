`default_nettype none

// 将一级表 PTE 转换为 SDPWU_FINISH_t

module sdpwu_sdt_l1_pte_to_pw_finish_item
import sdecoder_pkg::*;
import sdpwu_pkg::*;
(
    input  SDPWU_PTE_L1_t                       rdata_pte_l1,
    input  logic [PW_RDATA_ERR_WIDTH-1:0]       pw_mem_rdata_err,
    input  SDPWU_START_t                        pw_start_item,

    output SDPWU_FINISH_t                       pw_finish_item
);

    always_comb begin
        pw_finish_item = '0;
        pw_finish_item.sdmq_start_vector = pw_start_item.sdmq_start_vector;

        pw_finish_item.err[PW_FINISH_ERR_BIT_CTRL]        = pw_mem_rdata_err[PW_RDATA_ERR_BIT_CTRL];
        pw_finish_item.err[PW_FINISH_ERR_BIT_ECC]         = pw_mem_rdata_err[PW_RDATA_ERR_BIT_ECC];
        pw_finish_item.err[PW_FINISH_ERR_BIT_OOB]         = pw_mem_rdata_err[PW_RDATA_ERR_BIT_OOB];
        pw_finish_item.err[PW_FINISH_ERR_BIT_PTE_INVALID] = (rdata_pte_l1.valid != 1'b1);

        pw_finish_item.tag_item.pa_base = {
            pw_start_item.pa[PA_WIDTH-1:PA_HIGH_LSB],
            rdata_pte_l1.seg_base
        };
        pw_finish_item.tag_item.pa_up =
            rdata_pte_l1.seg_base + rdata_pte_l1.seg_len;

        pw_finish_item.data_item.eid          = rdata_pte_l1.eid;
        pw_finish_item.data_item.handle_id    = rdata_pte_l1.handle_id;
        pw_finish_item.data_item.handle_value = rdata_pte_l1.handle_value;
        pw_finish_item.data_item.s_pfn        = rdata_pte_l1.s_pfn;
    end

endmodule

`default_nettype wire
