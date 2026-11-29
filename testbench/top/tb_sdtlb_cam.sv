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
//   5. cam1 独立跑一遍, 确认两路互不影响;
//   6. 置无效握手: 装填在途 (T+0..T+3) 期间 inv_ready 必须为 0, 装填结束后放开, 接受后命中条目变无效.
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
    // 第二笔装填换个段 (段外地址那一侧的), 这样置无效 (只命中第一段) 不会把它清掉
    localparam SDTLB_TAG_ITEM_t  EXP_TAG2 = '{pa_base: {OTHER_HI, 5'd3}, pa_up: 5'd5};

    logic                       clk;
    logic                       rst_n;

    logic                       cam0_req_valid;
    logic                       cam0_req_ready;
    SDTLB_REQ_ITEM_t            cam0_req_item;
    logic                       cam0_hit_en;
    SDTLB_HIT_ITEM_t            cam0_hit_item;
    logic                       cam0_miss_en;
    SDTLB_REQ_ITEM_t            cam0_miss_item;

    logic                       cam1_req_valid;
    logic                       cam1_req_ready;
    SDTLB_REQ_ITEM_t            cam1_req_item;
    logic                       cam1_hit_en;
    SDTLB_HIT_ITEM_t            cam1_hit_item;
    logic                       cam1_miss_en;
    SDTLB_REQ_ITEM_t            cam1_miss_item;

    logic                       fill_valid;
    logic                       fill_ready;
    SDTLB_FILL_ITEM_t           fill_item;

    logic                       inv_valid;
    logic                       inv_ready;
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

        .cam0_req_valid     (cam0_req_valid     ),
        .cam0_req_ready     (cam0_req_ready     ),
        .cam0_req_item      (cam0_req_item      ),
        .cam0_hit_en        (cam0_hit_en        ),
        .cam0_hit_item      (cam0_hit_item      ),
        .cam0_miss_en       (cam0_miss_en       ),
        .cam0_miss_item     (cam0_miss_item     ),

        .cam1_req_valid     (cam1_req_valid     ),
        .cam1_req_ready     (cam1_req_ready     ),
        .cam1_req_item      (cam1_req_item      ),
        .cam1_hit_en        (cam1_hit_en        ),
        .cam1_hit_item      (cam1_hit_item      ),
        .cam1_miss_en       (cam1_miss_en       ),
        .cam1_miss_item     (cam1_miss_item     ),

        .fill_valid         (fill_valid         ),
        .fill_ready         (fill_ready         ),
        .fill_item          (fill_item          ),

        .inv_valid          (inv_valid          ),
        .inv_ready          (inv_ready          ),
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

    // 第 i 拍激励的 id / pa (越界返回 0)
    function automatic logic [REQ_ID_WIDTH-1:0] stim_id0(input int i);
        return (i >= 0) && (i < NSTIM) ? stim_id[i] : '0;
    endfunction

    function automatic logic [PA_WIDTH-1:0] stim_pa0(input int i);
        return (i >= 0) && (i < NSTIM) ? stim_pa[i] : '0;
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
        SDTLB_REQ_ITEM_t     exp_req_v;
        int                  i_hit;
        int                  i_miss;

        // 驱动口径: 每个 posedge 之后用 NBA 更新本拍输入, 再在本拍的 negedge 采样输出
        // (这样组合的 st0 在整拍内稳定, 第一级寄存器在下一拍才采到, 不会借用半拍)
        for (int c = 0; c < NCHECK; c++) begin
            @(posedge clk);
            cam0_req_valid <= (c < NSTIM) ? stim_en[c] : 1'b0;
            cam1_req_valid <= (c < NSTIM) ? stim_en[c] : 1'b0;
            if (c < NSTIM) begin
                cam0_req_item <= '{id: stim_id[c], pa: stim_pa[c]};
                cam1_req_item <= '{id: stim_id[c], pa: stim_pa[c]};
            end
            else begin
                cam0_req_item <= '0;
                cam1_req_item <= '0;
            end
            @(negedge clk);

            // ---- 采样本拍输出 ----
            i_hit  = c - LAT_HIT;
            i_miss = c - LAT_MISS;

            // 本 tb 的查表激励都发在"没有装填在途"的时候, 所以 ready 应该一直是 1
            chk($sformatf("第 %0d 拍 camN_req_ready", c),
                (cam0_req_ready === 1'b1) && (cam1_req_ready === 1'b1));

            // 响应 (晚 3 拍)
            en_v      = (i_hit >= 0) && (i_hit < NSTIM) ? stim_en[i_hit]  : 1'b0;
            exp_hit_v = (i_hit >= 0) && (i_hit < NSTIM) ? stim_hit[i_hit] : 1'b0;
            exp_req_v = '{id: stim_id0(i_hit), pa: stim_pa0(i_hit)};
            if (use_cam1) begin
                chk($sformatf("第 %0d 拍 cam1_hit_en", c), (cam1_hit_en === exp_hit_v));
                chk($sformatf("第 %0d 拍 cam1_hit_item.req_item", c),
                    (cam1_hit_item.req_item === exp_req_v));
            end
            else begin
                chk($sformatf("第 %0d 拍 cam0_hit_en", c), (cam0_hit_en === exp_hit_v));
                chk($sformatf("第 %0d 拍 cam0_hit_item.req_item", c),
                    (cam0_hit_item.req_item === exp_req_v));
                if (exp_hit_v) begin
                    chk($sformatf("第 %0d 拍 cam0_hit_item.tag_item", c),  (cam0_hit_item.tag_item  === EXP_TAG));
                    chk($sformatf("第 %0d 拍 cam0_hit_item.data_item", c), (cam0_hit_item.data_item === EXP_DATA));
                end
            end

            // 请求信息 (req_en / req_item) 也要一路跟到 st3, 和响应同拍
            en_v = (i_hit >= 0) && (i_hit < NSTIM) ? stim_en[i_hit] : 1'b0;
            if (use_cam1) begin
                chk($sformatf("第 %0d 拍 cam1_req_en_st3", c), (dut.cam1_req_en_st3 === en_v));
                chk($sformatf("第 %0d 拍 cam1_req_item_st3", c), (dut.cam1_req_item_st3 === exp_req_v));
            end
            else begin
                chk($sformatf("第 %0d 拍 cam0_req_en_st3", c), (dut.cam0_req_en_st3 === en_v));
                chk($sformatf("第 %0d 拍 cam0_req_item_st3", c), (dut.cam0_req_item_st3 === exp_req_v));
            end

            // 未命中请求 (晚 1 拍); 只有"有请求且没命中"才发
            if (use_cam1) begin
                exp_miss_v = ((i_miss >= 0) && (i_miss < NSTIM)) ?
                             (stim_en[i_miss] && !stim_hit[i_miss]) : 1'b0;
                chk($sformatf("第 %0d 拍 cam1_miss_en", c), (cam1_miss_en === exp_miss_v));
                if (exp_miss_v) begin
                    exp_req_v = '{id: stim_id[i_miss], pa: stim_pa[i_miss]};
                    chk($sformatf("第 %0d 拍 cam1_miss_item", c), (cam1_miss_item === exp_req_v));
                end
            end
            else begin
                exp_miss_v = ((i_miss >= 0) && (i_miss < NSTIM)) ?
                             (stim_en[i_miss] && !stim_hit[i_miss]) : 1'b0;
                chk($sformatf("第 %0d 拍 cam0_miss_en", c), (cam0_miss_en === exp_miss_v));
                if (exp_miss_v) begin
                    exp_req_v = '{id: stim_id[i_miss], pa: stim_pa[i_miss]};
                    chk($sformatf("第 %0d 拍 cam0_miss_item", c), (cam0_miss_item === exp_req_v));
                end
            end

            if ($test$plusargs("DBG")) begin
                $display("cyc=%0d pa=%h req=%b | st0=%b st1=%b st2=%b | hit_en=%b | miss_en=%b miss_pa=%h",
                         c, cam0_req_item.pa, cam0_req_valid,
                         dut.cam0_hit_en_st0, dut.cam0_hit_en_st1, dut.cam0_hit_en_st2,
                         cam0_hit_en, cam0_miss_en, cam0_miss_item.pa);
            end

        end
    endtask

    initial begin
        // 复位期间所有输入拉 0
        cam0_req_valid = 1'b0;
        cam0_req_item = '0;
        cam1_req_valid = 1'b0;
        cam1_req_item = '0;
        fill_valid  = 1'b0;
        fill_item = '0;
        inv_valid   = 1'b0;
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
        @(posedge clk);                     // T+0: 发起装填 (空闲, fill_ready 当拍就有效)
        fill_valid <= 1'b1;
        fill_item  <= '{tag_item: EXP_TAG, data_item: EXP_DATA};   // 赋值语境, 合法
        @(negedge clk);
        chk("空闲时 fill_ready 立即有效", (fill_ready === 1'b1));
        @(posedge clk);                     // T+1: 装填已经在途, 这时再拉置无效
        fill_valid <= 1'b0;
        // 地址故意不匹配, 免得它被接受后把条目清掉
        inv_valid   <= 1'b1;
        inv_sel     <= 1'b1;
        inv_sel_pa  <= {OTHER_HI, 5'd4};

        @(negedge clk);
        chk("装填在途也立即接受置无效",               (inv_ready === 1'b1));
        chk("装填在途 T+1 拍 camN_req_ready 必须为 0", (cam0_req_ready === 1'b0));
        @(posedge clk);                     // E 这一拍把 inv_start 采进去, 之后才可以撤 valid
        inv_valid <= 1'b0;
        @(negedge clk);
        chk("置无效占用期第 1 拍 inv_ready 拉低",      (inv_ready === 1'b0));
        chk("装填在途 T+2 拍 camN_req_ready 必须为 0", (cam0_req_ready === 1'b0));
        @(posedge clk);
        @(negedge clk);
        chk("装填在途 T+3 拍 camN_req_ready 必须为 0", (cam0_req_ready === 1'b0));
        @(posedge clk);
        @(negedge clk);
        chk("装填在途结束后 camN_req_ready 放开",    (cam0_req_ready === 1'b1));
        chk("置无效结束后 inv_ready 重新有效",       (inv_ready === 1'b1));
        inv_sel   <= 1'b0;
        chk("装填后条目变成有效", (dut.tag_valid_vector[0] === 1'b1));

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
        // 4) 置无效: 空闲时当拍接受, 握手当拍 + 后 2 拍都算占用, 最后 1 拍才把命中条目拉成无效;
        //    占用期间不收新装填 (fill_ready = ~inv_busy), 装填等占用结束才被收
        $display("");
        $display("--------------------------------------------------------------");
        $display("置无效: 空闲时立即接受, 命中条目的 Valid 被拉低");
        @(posedge clk);                     // c: 拉起置无效, 同拍也发一笔装填 (换个段)
        inv_valid  <= 1'b1;
        inv_sel    <= 1'b1;
        inv_sel_pa <= FILL_PA_BASE;
        fill_valid <= 1'b1;
        fill_item  <= '{tag_item: EXP_TAG2, data_item: EXP_DATA};
        @(negedge clk);                     // c: 置无效被接受, 装填被挡住
        chk("空闲时 inv_ready 立即有效",          (inv_ready === 1'b1));
        chk("置无效握手当拍 fill_ready 就拉低",   (fill_ready === 1'b0));
        @(posedge clk);                     // -> c+1: 握手完成, valid 可以撤
        inv_valid <= 1'b0;
        @(negedge clk);                     // c+1
        chk("置无效期间 inv_ready 拉低",        (inv_ready === 1'b0));
        chk("占用期间 fill_valid 有效也不收",   (fill_ready === 1'b0));
        chk("装填还没进流水",                   (dut.fill_busy_cnt === 2'd0));
        chk("置无效第 1 拍还没生效",            (dut.tag_valid_vector[0] === 1'b1));
        @(posedge clk);                     // -> c+2
        @(negedge clk);                     // c+2
        chk("置无效第 2 拍还没生效",            (dut.tag_valid_vector[0] === 1'b1));
        chk("占用期间仍然不收装填",             (fill_ready === 1'b0));
        @(posedge clk);                     // -> c+3: inv_done (c+2) 生效; 装填这拍被收
        @(negedge clk);                     // c+3
        chk("置无效最后 1 拍生效, 条目变无效",  (dut.tag_valid_vector[0] === 1'b0));
        chk("占用结束后 fill_ready 放开",       (fill_ready === 1'b1));
        @(posedge clk);                     // -> c+4: 装填进流水
        fill_valid <= 1'b0;
        @(negedge clk);                     // c+4
        chk("装填在占用结束后被收下",           (dut.fill_busy_cnt === 2'd1));
        @(posedge clk);                     // -> c+5: 条目的 valid 置起
        @(negedge clk);                     // c+5
        chk("等下来的装填重新占用了刚清掉的条目", (dut.tag_valid_vector[0] === 1'b1));
        chk("置无效结束后 inv_ready 重新有效",  (inv_ready === 1'b1));
        inv_sel <= 1'b0;

        // ------------------------------------------------------------------
        // 5) 置无效 vs 装填的先后: 装填在途时给出"匹配该装填"的置无效,
        //    最终必须是置无效赢 (装填先落进条目, 3 拍后被置无效清掉)
        $display("");
        $display("--------------------------------------------------------------");
        $display("装填在途的置无效: 装填先落地, 置无效 3 拍后把它清掉");
        @(posedge clk);                     // T+0: 发起装填 (进最低空闲条目 0)
        fill_valid <= 1'b1;
        fill_item  <= '{tag_item: EXP_TAG, data_item: EXP_DATA};
        @(posedge clk);                     // T+1: 装填在途, 给匹配的置无效
        fill_valid <= 1'b0;
        inv_valid  <= 1'b1;
        inv_sel    <= 1'b1;
        inv_sel_pa <= FILL_PA_BASE;
        @(posedge clk);                     // -> T+2: 装填已经把 valid 置起来 (落进 entry 1)
        @(negedge clk);
        chk("装填先落地 (valid=1)",        (dut.tag_valid_vector[1] === 1'b1));
        @(posedge clk);                     // -> T+3
        @(posedge clk);                     // -> T+4: 置无效生效
        @(negedge clk);
        chk("置无效后清掉 (置无效赢)",     (dut.tag_valid_vector[1] === 1'b0));
        inv_valid <= 1'b0;
        inv_sel   <= 1'b0;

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
