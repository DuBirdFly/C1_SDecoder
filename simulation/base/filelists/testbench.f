// utility files
./testbench/utils/utils_pkg.svh
./testbench/utils/dump_wave_pkg.svh

// include directories for package includes (按 <area>/sdecoder/ 的目录组织)
+incdir+./testbench/env/sdecoder
+incdir+./testbench/seqlib/sdecoder
+incdir+./testbench/env/sdior
+incdir+./testbench/env/sdtlb
+incdir+./testbench/ral/sdior
+incdir+./testbench/seqlib/sdior
+incdir+./testbench/seqlib/sdtlb
+incdir+./testbench/test
+incdir+./testbench/test/sdecoder
+incdir+./testbench/test/sdtlb

// interface files
./testbench/top/interface/sdtlb_if.sv
./testbench/top/interface/sdtlb_if_probe.sv
./testbench/top/interface/sdior_if.sv
./testbench/top/interface/sdecoder_if.sv
./testbench/top/interface/age_matrix_if.sv

// Testbench probe files
./testbench/top/interface/sdtlb_if_probe_bind.sv

// UVM files
./testbench/inc/uvm_header.svh
./testbench/seqlib/sdecoder/sdecoder_seq_pkg.svh
./testbench/seqlib/sdior/sdior_seq_pkg.svh
./testbench/seqlib/sdtlb/sdtlb_seq_pkg.svh
./testbench/env/sdecoder/sdecoder_env_pkg.svh
./testbench/ral/sdior/sdior_ral_pkg.svh
./testbench/env/sdior/sdior_env_pkg.svh
./testbench/env/sdtlb/sdtlb_env_pkg.svh
./testbench/test/test_pkg.svh

// Testbench model / top files
./testbench/top/model/crg_model.sv
./testbench/top/model/sdpwu_mem_model.sv
./testbench/top/top_uvm/tb_uvm_sdtlb.sv
./testbench/top/top_uvm/tb_uvm_sdecoder.sv
./testbench/top/top_unit/tb_sdtlb_tag_item.sv
./testbench/top/top_uvm/tb_uvm_sdior.sv
./testbench/top/top_unit/tb_age_matrix.sv
./testbench/top/top_unit/tb_rr_arb.sv
./testbench/top/top_unit/tb_icg.sv
./testbench/top/top_unit/tb_sdtlb_cam.sv
./testbench/top/top_unit/tb_slmd_calc.sv
./testbench/top/top_unit/tb_sdmq_item.sv
./testbench/top/top_unit/tb_sdmq.sv
./testbench/top/top_unit/tb_sdecoder.sv
./testbench/top/top_unit/tb_sdpwu.sv
./testbench/top/top_unit/tb_sdpwu_top.sv
./testbench/top/top_unit/tb_utils_pkg.sv
