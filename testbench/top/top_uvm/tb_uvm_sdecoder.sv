`timescale 1ns/1ps

// SDecoder 的 UVM 顶层: crg_model + sdecoder_if + sdecoder + run_test
//   用例名由 +UVM_TESTNAME 决定 (Makefile 里 TB_TOP=tb_uvm_sdecoder 时默认 SDecoderTestBase)
module tb_uvm_sdecoder;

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

    sdecoder_if sdecoder_if (.clk(clk), .rst_n(rst_n));

    sdecoder dut (
        .clk                    (clk                            ),
        .rst_n                  (rst_n                          ),

        .cam0_req_valid         (sdecoder_if.cam0_req_valid     ),
        .cam0_req_ready         (sdecoder_if.cam0_req_ready     ),
        .cam0_req_id            (sdecoder_if.cam0_req_id        ),
        .cam0_req_pa            (sdecoder_if.cam0_req_pa        ),
        .cam0_rsp_ready         (sdecoder_if.cam0_rsp_ready     ),
        .cam0_rsp_valid         (sdecoder_if.cam0_rsp_valid     ),
        .cam0_rsp_id            (sdecoder_if.cam0_rsp_id        ),
        .cam0_rsp_eid           (sdecoder_if.cam0_rsp_eid       ),
        .cam0_rsp_handle_id     (sdecoder_if.cam0_rsp_handle_id ),
        .cam0_rsp_handle_value  (sdecoder_if.cam0_rsp_handle_value),
        .cam0_rsp_sla           (sdecoder_if.cam0_rsp_sla       ),

        .cam1_req_valid         (sdecoder_if.cam1_req_valid     ),
        .cam1_req_ready         (sdecoder_if.cam1_req_ready     ),
        .cam1_req_id            (sdecoder_if.cam1_req_id        ),
        .cam1_req_pa            (sdecoder_if.cam1_req_pa        ),
        .cam1_rsp_ready         (sdecoder_if.cam1_rsp_ready     ),
        .cam1_rsp_valid         (sdecoder_if.cam1_rsp_valid     ),
        .cam1_rsp_id            (sdecoder_if.cam1_rsp_id        ),
        .cam1_rsp_eid           (sdecoder_if.cam1_rsp_eid       ),
        .cam1_rsp_handle_id     (sdecoder_if.cam1_rsp_handle_id ),
        .cam1_rsp_handle_value  (sdecoder_if.cam1_rsp_handle_value),
        .cam1_rsp_sla           (sdecoder_if.cam1_rsp_sla       ),

        .sdmq_rsp_ready         (sdecoder_if.sdmq_rsp_ready     ),
        .sdmq_rsp_valid         (sdecoder_if.sdmq_rsp_valid     ),
        .sdmq_rsp_id            (sdecoder_if.sdmq_rsp_id        ),
        .sdmq_rsp_eid           (sdecoder_if.sdmq_rsp_eid       ),
        .sdmq_rsp_handle_id     (sdecoder_if.sdmq_rsp_handle_id ),
        .sdmq_rsp_handle_value  (sdecoder_if.sdmq_rsp_handle_value),
        .sdmq_rsp_sla           (sdecoder_if.sdmq_rsp_sla       ),
        .sdmq_rsp_err           (sdecoder_if.sdmq_rsp_err       ),
        .sdmq_rsp_flushed       (sdecoder_if.sdmq_rsp_flushed   ),

        .pw_mem_raddr_id        (sdecoder_if.pw_mem_raddr_id    ),
        .pw_mem_raddr           (sdecoder_if.pw_mem_raddr       ),
        .pw_mem_raddr_valid     (sdecoder_if.pw_mem_raddr_valid ),
        .pw_mem_raddr_ready     (sdecoder_if.pw_mem_raddr_ready ),

        .pw_mem_rdata_id        (sdecoder_if.pw_mem_rdata_id    ),
        .pw_mem_rdata           (sdecoder_if.pw_mem_rdata       ),
        .pw_mem_rdata_err       (sdecoder_if.pw_mem_rdata_err   ),
        .pw_mem_rdata_valid     (sdecoder_if.pw_mem_rdata_valid ),
        .pw_mem_rdata_ready     (sdecoder_if.pw_mem_rdata_ready ),

        .ior_en                 (sdecoder_if.ior_en             ),
        .ior_write              (sdecoder_if.ior_write          ),
        .ior_waddr              (sdecoder_if.ior_waddr          ),
        .ior_wdata              (sdecoder_if.ior_wdata          ),
        .ior_raddr              (sdecoder_if.ior_raddr          ),
        .ior_rdata              (sdecoder_if.ior_rdata          )
    );

    // 本地 SDT 表模型在 testbench/env 下, 由 SdecoderEnv 创建

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_uvm_sdecoder, "+all");
        $display("===============================================");
    end
`endif

`ifdef DUMP_SVA
    initial begin
        $display("===============================================");
        $display("Dumping FSDB SVA");
        $fsdbDumpSVA(0, tb_uvm_sdecoder);
        $display("===============================================");
    end
`endif

    initial begin
        uvm_config_db#(virtual sdecoder_if)::set(null, "*", "vif", sdecoder_if);
        run_test();
    end

endmodule
