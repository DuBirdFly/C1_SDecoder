`timescale 1ns/1ps

// SDTLB 的 UVM 顶层: crg_model + sdtlb_if + sdtlb + run_test
//   用例名由 +UVM_TESTNAME 决定 (Makefile 里 TB_TOP=tb_uvm_sdtlb 时默认 SdtlbTestBase)
//   DUT 直接连接口 (不再有 wrapper 打拍): 三个接口都是 valid / ready 握手
module tb_uvm_sdtlb;

    import uvm_pkg::*;
    import test_pkg::*;

    logic clk;
    logic rst_n;

    // 时钟与复位由 crg_model 生成
    crg_model #(
        .CLK_FREQ ( 2_500 )
    ) u_crg (
        .clk     (clk      ),
        .rst_n   (rst_n    )
    );

    sdtlb_if sdtlb_if (.clk(clk), .rst_n(rst_n));

    sdtlb dut (
        .clk                (clk                        ),
        .rst_n              (rst_n                      ),

        .cam0_req_ready_en  (1'b1                       ),
        .cam0_req_valid     (sdtlb_if.cam0_req_valid    ),
        .cam0_req_ready     (sdtlb_if.cam0_req_ready    ),
        .cam0_req_item      (sdtlb_if.cam0_req_item     ),
        .cam0_hit_en        (sdtlb_if.cam0_hit_en       ),
        .cam0_hit_req_item  (sdtlb_if.cam0_hit_req_item ),
        .cam0_hit_tag_item  (sdtlb_if.cam0_hit_tag_item ),
        .cam0_hit_data_item (sdtlb_if.cam0_hit_data_item),
        .cam0_miss_en       (sdtlb_if.cam0_miss_en      ),
        .cam0_miss_item     (sdtlb_if.cam0_miss_item    ),

        .cam1_req_ready_en  (1'b1                       ),
        .cam1_req_valid     (sdtlb_if.cam1_req_valid    ),
        .cam1_req_ready     (sdtlb_if.cam1_req_ready    ),
        .cam1_req_item      (sdtlb_if.cam1_req_item     ),
        .cam1_hit_en        (sdtlb_if.cam1_hit_en       ),
        .cam1_hit_req_item  (sdtlb_if.cam1_hit_req_item ),
        .cam1_hit_tag_item  (sdtlb_if.cam1_hit_tag_item ),
        .cam1_hit_data_item (sdtlb_if.cam1_hit_data_item),
        .cam1_miss_en       (sdtlb_if.cam1_miss_en      ),
        .cam1_miss_item     (sdtlb_if.cam1_miss_item    ),

        .fill_valid         (sdtlb_if.fill_valid        ),
        .fill_ready         (sdtlb_if.fill_ready        ),
        .fill_tag_item      (sdtlb_if.fill_tag_item     ),
        .fill_data_item     (sdtlb_if.fill_data_item    ),

        .flush_en           (sdtlb_if.flush_en          ),
        .flush_all          (sdtlb_if.flush_all         ),
        .flush_sel          (sdtlb_if.flush_sel         ),
        .flush_sel_pa       (sdtlb_if.flush_sel_pa      )
    );

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_uvm_sdtlb, "+all");
        $display("===============================================");
    end
`endif

`ifdef DUMP_SVA
    initial begin
        $display("===============================================");
        $display("Dumping FSDB SVA");
        $fsdbDumpSVA(0, tb_uvm_sdtlb);
        $display("===============================================");
    end
`endif

    initial begin
        uvm_config_db#(virtual sdtlb_if)::set(null, "*", "vif", sdtlb_if);
        // monitor 看的是 bind 到 sdtlb 模块上的探针 (DUT 引脚)
        uvm_config_db#(virtual sdtlb_if_probe)::set(
            null, "*", "mon_vif", tb_uvm_sdtlb.dut.u_sdtlb_if_probe_bind
        );
        run_test();
    end

endmodule
