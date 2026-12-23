`default_nettype none

`timescale 1ns/1ps

// slmd_calc 单元自检 (不使用 UVM)
//
// 检查项:
//   1. CAM 命中时, id / eid / handle_id / handle_value 正确透传;
//   2. SLA 高 23 位由 S_PFN + (PA[34:30] - PA_Base[34:30]) 计算,
//      低 30 位取 req_item.pa[29:0];
//   3. req_en = 0 时 rsp_en = 0.

module tb_slmd_calc;

    import sdecoder_pkg::*;

    logic                           clk;
    logic                           rst_n;

    logic                           req_en_v;
    SDTLB_REQ_ITEM_t                req_item_v;
    SDTLB_TAG_ITEM_t                req_tag_item_v;
    SDTLB_DATA_ITEM_t               req_data_item_v;
    logic                           req_flushed_v;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]  req_pw_err_v;

    logic                           req_en;
    SDTLB_REQ_ITEM_t                req_item;
    SDTLB_TAG_ITEM_t                req_tag_item;
    SDTLB_DATA_ITEM_t               req_data_item;
    logic                           req_flushed;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]  req_pw_err;

    logic                           rsp_en;
    logic [REQ_ID_WIDTH-1:0]        rsp_id;
    logic [EID_WIDTH-1:0]           rsp_eid;
    logic [HANDLE_ID_WIDTH-1:0]     rsp_handle_id;
    logic [HANDLE_VALUE_WIDTH-1:0]  rsp_handle_value;
    logic [SLA_WIDTH-1:0]           rsp_sla;
    logic                           rsp_flushed;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]  rsp_pw_err;

    int unsigned                    checks = 0;
    int unsigned                    errors = 0;

    crg_model #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk     (clk    ),
        .rst_n   (rst_n  )
    );

    slmd_calc dut (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .req_en             (req_en             ),
        .req_item           (req_item           ),
        .req_tag_item       (req_tag_item       ),
        .req_data_item      (req_data_item      ),
        .req_flushed        (req_flushed        ),
        .req_pw_err         (req_pw_err         ),

        .rsp_en             (rsp_en             ),
        .rsp_id             (rsp_id             ),
        .rsp_eid            (rsp_eid            ),
        .rsp_handle_id      (rsp_handle_id      ),
        .rsp_handle_value   (rsp_handle_value   ),
        .rsp_sla            (rsp_sla            ),
        .rsp_flushed        (rsp_flushed        ),
        .rsp_pw_err         (rsp_pw_err         )
    );

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_slmd_calc, "+all");
        $display("===============================================");
    end
`endif

`ifdef DUMP_SVA
    initial begin
        $display("===============================================");
        $display("Dumping FSDB SVA");
        $fsdbDumpSVA(0, tb_slmd_calc);
        $display("===============================================");
    end
`endif

    task automatic chk(input string name, input logic cond);
        checks++;
        if (cond !== 1'b1) begin
            errors++;
            $display("[ERROR] @%0t: %s", $realtime, name);
        end
        else begin
            $display("ok   %s", name);
        end
    endtask

    function automatic logic [SLA_WIDTH-1:0] calc_sla(
        input logic [PA_WIDTH-1:0]          pa,
        input logic [PA_BASE_WIDTH-1:0]     pa_base,
        input logic [S_PFN_WIDTH-1:0]       s_pfn
    );
        logic [S_PFN_WIDTH-1:0] sla_base;
        sla_base = s_pfn + pa[PA_BASE_LSB +: PA_UP_WIDTH] - pa_base[PA_UP_WIDTH-1:0];
        return {sla_base, pa[PA_BASE_LSB-1:0]};
    endfunction

    // negedge 更新激励, posedge 采样组合输出
    task automatic step();
        @(negedge clk);
        req_en        <= req_en_v;
        req_item      <= req_item_v;
        req_tag_item  <= req_tag_item_v;
        req_data_item <= req_data_item_v;
        req_flushed   <= req_flushed_v;
        req_pw_err    <= req_pw_err_v;

        @(posedge clk);
    endtask

    initial begin
        req_en_v        = 1'b0;
        req_item_v      = '0;
        req_tag_item_v  = '0;
        req_data_item_v = '0;
        req_flushed_v   = 1'b0;
        req_pw_err_v    = '0;

        wait (rst_n === 1'b1);
        repeat (2) step();

        // ------------------------------------------------------------------
        // 命中: 第一组数据
        // ------------------------------------------------------------------
        req_en_v = 1'b1;
        req_item_v.id = 4'h1;
        req_item_v.pa = '0;
        req_item_v.pa[34:30] = 5'd5;
        req_item_v.pa[29:0]  = 30'h1234567;
        req_tag_item_v.pa_base = '0;
        req_tag_item_v.pa_base[4:0] = 5'd2;
        req_tag_item_v.pa_up = 5'd9;
        req_data_item_v.eid = 11'h123;
        req_data_item_v.handle_id = 11'h456;
        req_data_item_v.handle_value = 10'h0ab;
        req_data_item_v.s_pfn = 23'h100;
        req_flushed_v = 1'b1;
        req_pw_err_v  = 4'h5;
        step();
        chk("命中 rsp_en = 1", rsp_en === 1'b1);
        chk("命中 id",         rsp_id === 4'h1);
        chk("命中 eid",        rsp_eid === 11'h123);
        chk("命中 handle_id",  rsp_handle_id === 11'h456);
        chk("命中 handle_value", rsp_handle_value === 10'h0ab);
        chk("命中 SLA",        rsp_sla === calc_sla(
            req_item_v.pa, req_tag_item_v.pa_base, req_data_item_v.s_pfn));
        chk("命中 flushed",    rsp_flushed === 1'b1);
        chk("命中 pw_err",     rsp_pw_err === 4'h5);

        // ------------------------------------------------------------------
        // 命中: 第二组数据
        // ------------------------------------------------------------------
        req_item_v.id = 4'h2;
        req_item_v.pa = '0;
        req_item_v.pa[34:30] = 5'd7;
        req_item_v.pa[29:0]  = 30'h2345678;
        req_tag_item_v.pa_base = '0;
        req_tag_item_v.pa_base[4:0] = 5'd3;
        req_tag_item_v.pa_up = 5'd10;
        req_data_item_v.eid = 11'h234;
        req_data_item_v.handle_id = 11'h567;
        req_data_item_v.handle_value = 10'h1bc;
        req_data_item_v.s_pfn = 23'h200;
        req_flushed_v = 1'b0;
        req_pw_err_v  = 4'h2;
        step();
        chk("第二组命中 rsp_en = 1", rsp_en === 1'b1);
        chk("第二组命中 id",         rsp_id === 4'h2);
        chk("第二组命中 eid",        rsp_eid === 11'h234);
        chk("第二组命中 handle_id",  rsp_handle_id === 11'h567);
        chk("第二组命中 handle_value", rsp_handle_value === 10'h1bc);
        chk("第二组命中 SLA",        rsp_sla === calc_sla(
            req_item_v.pa, req_tag_item_v.pa_base, req_data_item_v.s_pfn));
        chk("第二组命中 flushed",    rsp_flushed === 1'b0);
        chk("第二组命中 pw_err",     rsp_pw_err === 4'h2);

        // ------------------------------------------------------------------
        // 未命中
        // ------------------------------------------------------------------
        req_en_v = 1'b0;
        req_flushed_v = 1'b1;
        req_pw_err_v  = 4'h3;
        step();
        chk("未命中 rsp_en = 0", rsp_en === 1'b0);
        chk("未命中 flushed 透传", rsp_flushed === 1'b1);
        chk("未命中 pw_err 透传",  rsp_pw_err === 4'h3);

        // ------------------------------------------------------------------
        $display("\n--------------------------------------------------------------");
        $display("%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "slmd_calc 单元自检失败: %0d 条", errors);
        end
        $finish;
    end

endmodule

`default_nettype wire
