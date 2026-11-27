`default_nettype none

`timescale 1ns/1ps

// sdtlb 查表流水 + 未命中请求的单元自检 (不使用 UVM)
//
// 时序口径见 doc/design_plan/wavedrom_render/sdtlb/sdtlb_cam_req.json5:
//   st0 (请求拍): 组合比较得到命中向量
//   st1         : 命中向量打拍, 组合选 Tag, 组合出未命中请求
//   st2         : 命中向量再打一拍, 组合出 hit, 组合选 DATA
//   st3         : hit / Tag / DATA 一起打拍输出
// 所以 **响应比请求晚 3 拍**, **未命中请求比请求晚 1 拍**.
//
// 检查项:
//   1. 装填一个段 (PA[47:35]=0x100, PA[34:30]=3..5) 之后, 段内地址命中, 段外不命中;
//   2. 响应晚 3 拍: hit / tag_item / data_item 一起出现, 其它拍 hit 为 0;
//   3. 未命中请求晚 1 拍: en 与 pa 都对得上, 命中的请求不会发出未命中请求;
//   4. 背靠背 (hit / hit / miss / hit) 时响应不串拍;
//   5. cam1 独立跑一遍, 确认两路互不影响.
module tb_sdtlb_cam;

    import sdecoder_pkg::*;

    localparam int LAT_HIT  = 3;        // 响应延迟
    localparam int LAT_MISS = 1;        // 未命中请求延迟

    localparam logic [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] SEG_HI   = 13'h100;   // PA[47:35]
    localparam logic [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] OTHER_HI = 13'h200;
    localparam logic [PA_UP_WIDTH-1:0]               SEG_BASE = 5'd3;      // PA[34:30]
    localparam logic [PA_UP_WIDTH-1:0]               SEG_END  = 5'd5;

    // 装填内容
    localparam logic [PA_BASE_WIDTH-1:0] FILL_PA_BASE = {SEG_HI, SEG_BASE};
    localparam logic [PA_UP_WIDTH-1:0]   FILL_PA_UP   = SEG_END;
    localparam logic [EID_WIDTH-1:0]         FILL_EID         = 11'h123;
    localparam logic [TOKEN_ID_WIDTH-1:0]    FILL_TOKEN_ID    = 11'h456;
    localparam logic [TOKEN_VALUE_WIDTH-1:0] FILL_TOKEN_VALUE = 10'h0ab;
    localparam logic [S_PFN_WIDTH-1:0]       FILL_S_PFN       = 23'h55555;

    // 段内 / 段外地址 (PA[47:35] + PA[34:30] + PA[29:0]=0)
    localparam logic [PA_WIDTH-1:0] PA_IN  = {SEG_HI,   5'd4, {(PA_WIDTH-PA_BASE_WIDTH){1'b0}}};
    localparam logic [PA_WIDTH-1:0] PA_IN2 = {SEG_HI,   5'd5, {(PA_WIDTH-PA_BASE_WIDTH){1'b0}}};
    localparam logic [PA_WIDTH-1:0] PA_OUT = {OTHER_HI, 5'd4, {(PA_WIDTH-PA_BASE_WIDTH){1'b0}}};

    // 期望的 Tag / Data
    localparam SDTLB_TAG_ITEM_t  EXP_TAG  = '{pa_base: FILL_PA_BASE, pa_up: FILL_PA_UP};
    localparam SDTLB_DATA_ITEM_t EXP_DATA = '{eid: FILL_EID, token_id: FILL_TOKEN_ID,
                                             token_value: FILL_TOKEN_VALUE, s_pfn: FILL_S_PFN};

    logic                       clk;
    logic                       rst_n;

    logic                       cam0_req_en;
    logic [PA_WIDTH-1:0]        cam0_req_pa;
    logic [REQ_ID_WIDTH-1:0]    cam0_req_id;
    logic                       cam0_hit;
    SDTLB_TAG_ITEM_t            cam0_hit_tag_item;
    SDTLB_DATA_ITEM_t           cam0_hit_data_item;
    logic [REQ_ID_WIDTH-1:0]    cam0_hit_id;
    logic                       cam0_miss_en;
    logic [PA_WIDTH-1:0]        cam0_miss_pa;
    logic [REQ_ID_WIDTH-1:0]    cam0_miss_id;

    logic                       cam1_req_en;
    logic [PA_WIDTH-1:0]        cam1_req_pa;
    logic [REQ_ID_WIDTH-1:0]    cam1_req_id;
    logic                       cam1_hit;
    SDTLB_TAG_ITEM_t            cam1_hit_tag_item;
    SDTLB_DATA_ITEM_t           cam1_hit_data_item;
    logic [REQ_ID_WIDTH-1:0]    cam1_hit_id;
    logic                       cam1_miss_en;
    logic [PA_WIDTH-1:0]        cam1_miss_pa;
    logic [REQ_ID_WIDTH-1:0]    cam1_miss_id;

    logic                       fill_en;
    logic [PA_BASE_WIDTH-1:0]   fill_pa_base;
    logic [PA_UP_WIDTH-1:0]     fill_pa_up;
    logic [EID_WIDTH-1:0]       fill_eid;
    logic [TOKEN_ID_WIDTH-1:0]  fill_token_id;
    logic [TOKEN_VALUE_WIDTH-1:0] fill_token_value;
    logic [S_PFN_WIDTH-1:0]     fill_s_pfn;

    logic                       inv_en;
    logic                       inv_all;
    logic                       inv_sel;
    logic [PA_BASE_WIDTH-1:0]   inv_sel_pa;

    int unsigned                checks = 0;
    int unsigned                errors = 0;

    // 一拍一条激励, 跑完后再多跑几拍把流水排空
    localparam int NSTIM  = 6;
    localparam int NCHECK = NSTIM + LAT_HIT + 1;

    logic                stim_en  [NSTIM];
    logic [PA_WIDTH-1:0] stim_pa  [NSTIM];
    logic [REQ_ID_WIDTH-1:0] stim_id [NSTIM];
    logic                stim_hit [NSTIM];      // 期望这一笔命中

    crg #(
        .CLK_FREQ ( 100 )                       // 10 ns 周期
    ) u_crg (
        .clk   (clk  ),
        .rst_n (rst_n)
    );

    sdtlb dut (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .cam0_req_en        (cam0_req_en        ),
        .cam0_req_pa        (cam0_req_pa        ),
        .cam0_req_id        (cam0_req_id        ),
        .cam0_hit           (cam0_hit           ),
        .cam0_hit_tag_item  (cam0_hit_tag_item  ),
        .cam0_hit_data_item (cam0_hit_data_item ),
        .cam0_hit_id        (cam0_hit_id        ),
        .cam0_miss_en   (cam0_miss_en   ),
        .cam0_miss_pa   (cam0_miss_pa   ),
        .cam0_miss_id   (cam0_miss_id   ),

        .cam1_req_en        (cam1_req_en        ),
        .cam1_req_pa        (cam1_req_pa        ),
        .cam1_req_id        (cam1_req_id        ),
        .cam1_hit           (cam1_hit           ),
        .cam1_hit_tag_item  (cam1_hit_tag_item  ),
        .cam1_hit_data_item (cam1_hit_data_item ),
        .cam1_hit_id        (cam1_hit_id        ),
        .cam1_miss_en   (cam1_miss_en   ),
        .cam1_miss_pa   (cam1_miss_pa   ),
        .cam1_miss_id   (cam1_miss_id   ),

        .fill_en            (fill_en            ),
        .fill_pa_base       (fill_pa_base       ),
        .fill_pa_up         (fill_pa_up         ),
        .fill_eid           (fill_eid           ),
        .fill_token_id      (fill_token_id      ),
        .fill_token_value   (fill_token_value   ),
        .fill_s_pfn         (fill_s_pfn         ),

        .inv_en             (inv_en             ),
        .inv_all            (inv_all            ),
        .inv_sel            (inv_sel            ),
        .inv_sel_pa         (inv_sel_pa         )
    );

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_sdtlb_cam, "+all");
        $display("===============================================");
    end
`endif

    // 第 i 拍激励的 id (越界返回 0)
    function automatic logic [REQ_ID_WIDTH-1:0] stim_id0(input int i);
        return (i >= 0) && (i < NSTIM) ? stim_id[i] : '0;
    endfunction

    task automatic chk(input string name, input logic cond);
        checks++;
        if (!cond) begin
            errors++;
            $display("[ERROR] @%0t: %s", $realtime, name);
        end
    endtask

    // 逐拍驱动 cam0 / cam1: 每拍在 negedge 采样, 然后驱动下一拍
    task automatic run_cam(input bit use_cam1);
        logic                en_v;
        logic [PA_WIDTH-1:0] pa_v;
        logic                exp_hit_v;
        logic                exp_miss_v;
        int                  i_hit;
        int                  i_miss;

        // 驱动口径: 每个 posedge 之后用 NBA 更新本拍输入, 再在本拍的 negedge 采样输出
        // (这样组合的 st0 在整拍内稳定, 第一级寄存器在下一拍才采到, 不会借用半拍)
        for (int c = 0; c < NCHECK; c++) begin
            @(posedge clk);
            cam0_req_en <= (c < NSTIM) ? stim_en[c] : 1'b0;
            cam0_req_pa <= (c < NSTIM) ? stim_pa[c] : '0;
            cam0_req_id <= (c < NSTIM) ? stim_id[c] : '0;
            cam1_req_en <= (c < NSTIM) ? stim_en[c] : 1'b0;
            cam1_req_pa <= (c < NSTIM) ? stim_pa[c] : '0;
            cam1_req_id <= (c < NSTIM) ? stim_id[c] : '0;
            @(negedge clk);

            // ---- 采样本拍输出 ----
            i_hit  = c - LAT_HIT;
            i_miss = c - LAT_MISS;

            // 响应 (晚 3 拍)
            en_v     = (i_hit >= 0) && (i_hit < NSTIM) ? stim_en[i_hit]  : 1'b0;
            exp_hit_v = (i_hit >= 0) && (i_hit < NSTIM) ? stim_hit[i_hit] : 1'b0;
            if (use_cam1) begin
                chk($sformatf("第 %0d 拍 cam1_hit", c), (cam1_hit === exp_hit_v));
                chk($sformatf("第 %0d 拍 cam1_hit_id", c), (cam1_hit_id === stim_id0(i_hit)));
            end
            else begin
                chk($sformatf("第 %0d 拍 cam0_hit", c), (cam0_hit === exp_hit_v));
                chk($sformatf("第 %0d 拍 cam0_hit_id", c), (cam0_hit_id === stim_id0(i_hit)));
                if (exp_hit_v) begin
                    chk($sformatf("第 %0d 拍 cam0_hit_tag_item", c),  (cam0_hit_tag_item  === EXP_TAG));
                    chk($sformatf("第 %0d 拍 cam0_hit_data_item", c), (cam0_hit_data_item === EXP_DATA));
                end
            end

            // 请求信息 (req_en / req_pa / req_id) 也要一路跟到 st3, 和响应同拍
            en_v = (i_hit >= 0) && (i_hit < NSTIM) ? stim_en[i_hit] : 1'b0;
            pa_v = (i_hit >= 0) && (i_hit < NSTIM) ? stim_pa[i_hit] : '0;
            if (use_cam1) begin
                chk($sformatf("第 %0d 拍 cam1_req_id_st3", c), (dut.cam1_req_id_st3 === stim_id0(i_hit)));
            end
            else begin
                chk($sformatf("第 %0d 拍 cam0_req_en_st3", c), (dut.cam0_req_en_st3 === en_v));
                chk($sformatf("第 %0d 拍 cam0_req_pa_st3", c), (dut.cam0_req_pa_st3 === pa_v));
                chk($sformatf("第 %0d 拍 cam0_req_id_st3", c), (dut.cam0_req_id_st3 === stim_id0(i_hit)));
            end

            // 未命中请求 (晚 1 拍); 只有"有请求且没命中"才发
            if (use_cam1) begin
                exp_miss_v = ((i_miss >= 0) && (i_miss < NSTIM)) ?
                             (stim_en[i_miss] && !stim_hit[i_miss]) : 1'b0;
                chk($sformatf("第 %0d 拍 cam1_miss_en", c), (cam1_miss_en === exp_miss_v));
                if (exp_miss_v) begin
                    chk($sformatf("第 %0d 拍 cam1_miss_pa", c),
                        (cam1_miss_pa === stim_pa[i_miss]));
                    chk($sformatf("第 %0d 拍 cam1_miss_id", c),
                        (cam1_miss_id === stim_id[i_miss]));
                end
            end
            else begin
                exp_miss_v = ((i_miss >= 0) && (i_miss < NSTIM)) ?
                             (stim_en[i_miss] && !stim_hit[i_miss]) : 1'b0;
                chk($sformatf("第 %0d 拍 cam0_miss_en", c), (cam0_miss_en === exp_miss_v));
                if (exp_miss_v) begin
                    chk($sformatf("第 %0d 拍 cam0_miss_pa", c),
                        (cam0_miss_pa === stim_pa[i_miss]));
                    chk($sformatf("第 %0d 拍 cam0_miss_id", c),
                        (cam0_miss_id === stim_id[i_miss]));
                end
            end

            if ($test$plusargs("DBG")) begin
                $display("cyc=%0d pa=%h req=%b | st0=%b s1=%b s2=%b s3=%b | hit=%b | miss_en=%b miss_pa=%h",
                         c, cam0_req_pa, cam0_req_en,
                         dut.cam0_hit_st0, dut.cam0_hit_st1, dut.cam0_hit_st2, dut.cam0_hit_st3,
                         cam0_hit, cam0_miss_en, cam0_miss_pa);
            end

        end
    endtask

    initial begin
        // 复位期间所有输入拉 0
        cam0_req_en = 1'b0;
        cam0_req_pa = '0;
        cam0_req_id = '0;
        cam1_req_en = 1'b0;
        cam1_req_pa = '0;
        cam1_req_id = '0;
        fill_en     = 1'b0;
        fill_pa_base = '0;
        fill_pa_up   = '0;
        fill_eid     = '0;
        fill_token_id    = '0;
        fill_token_value = '0;
        fill_s_pfn   = '0;
        inv_en      = 1'b0;
        inv_all     = 1'b0;
        inv_sel     = 1'b0;
        inv_sel_pa  = '0;

        wait (rst_n === 1'b1);
        repeat (2) @(posedge clk);

        // ------------------------------------------------------------------
        // 1) 装填一个段: 请求拍 T+0, T+2 写 TAG, T+3 写 DATA, T+3 起才能查表
        $display("");
        $display("--------------------------------------------------------------");
        $display("装填一个段: PA[47:35]=0x100, PA[34:30]=%0d..%0d", SEG_BASE, SEG_END);
        @(posedge clk);
        fill_en      <= 1'b1;
        fill_pa_base <= FILL_PA_BASE;
        fill_pa_up   <= FILL_PA_UP;
        fill_eid     <= FILL_EID;
        fill_token_id    <= FILL_TOKEN_ID;
        fill_token_value <= FILL_TOKEN_VALUE;
        fill_s_pfn   <= FILL_S_PFN;
        @(posedge clk);
        fill_en <= 1'b0;
        // 装填请求拍是 T+0, T+2 写 TAG (那拍禁止查表), T+3 写 DATA 且起就能查表
        repeat (2) @(posedge clk);          // 走到 T+2
        @(negedge clk);
        chk("装填后条目变成有效", (dut.tag_valid_vector[0] === 1'b1));
        @(posedge clk);                     // 走到 T+3, 从下一拍开始驱动查表

        // ------------------------------------------------------------------
        // 2) cam0: 命中 / 命中 / 未命中 / 命中, 背靠背打
        $display("");
        $display("--------------------------------------------------------------");
        $display("cam0 背靠背查表: hit / hit / miss / hit");
        stim_en[0] = 1'b1; stim_pa[0] = PA_IN;   stim_hit[0] = 1'b1; stim_id[0] = 8'h10;
        stim_en[1] = 1'b1; stim_pa[1] = PA_IN2;  stim_hit[1] = 1'b1;  stim_id[1] = 8'h11;
        stim_en[2] = 1'b1; stim_pa[2] = PA_OUT;  stim_hit[2] = 1'b0;  stim_id[2] = 8'h12;
        stim_en[3] = 1'b1; stim_pa[3] = PA_IN;   stim_hit[3] = 1'b1;  stim_id[3] = 8'h13;
        stim_en[4] = 1'b0; stim_pa[4] = '0;      stim_hit[4] = 1'b0; stim_id[4] = '0;
        stim_en[5] = 1'b0; stim_pa[5] = '0;      stim_hit[5] = 1'b0; stim_id[5] = '0;
        run_cam(.use_cam1(1'b0));

        // ------------------------------------------------------------------
        // 3) cam1 独立跑一遍: 同一个段内地址应该也能命中 (两路共用一个 CAM 阵列)
        $display("");
        $display("--------------------------------------------------------------");
        $display("cam1 独立查表: hit / miss");
        stim_en[0] = 1'b1; stim_pa[0] = PA_IN2;  stim_hit[0] = 1'b1;  stim_id[0] = 8'h20;
        stim_en[1] = 1'b1; stim_pa[1] = PA_OUT;  stim_hit[1] = 1'b0;  stim_id[1] = 8'h21;
        stim_en[2] = 1'b0; stim_pa[2] = '0;      stim_hit[2] = 1'b0; stim_id[2] = '0;
        stim_en[3] = 1'b0; stim_pa[3] = '0;      stim_hit[3] = 1'b0; stim_id[3] = '0;
        stim_en[4] = 1'b0; stim_pa[4] = '0;      stim_hit[4] = 1'b0; stim_id[4] = '0;
        stim_en[5] = 1'b0; stim_pa[5] = '0;      stim_hit[5] = 1'b0; stim_id[5] = '0;
        run_cam(.use_cam1(1'b1));

        // ------------------------------------------------------------------
        $display("");
        $display("--------------------------------------------------------------");
        $display("%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "sdtlb 查表单元自检失败: %0d 条", errors);
        end
        $finish;
    end

endmodule

`default_nettype wire
