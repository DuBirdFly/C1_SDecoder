`default_nettype none

`timescale 1ns/1ps

// sdtlb 查表流水 + 未命中请求的单元自检 (不使用 UVM)
//
// 时序口径见 doc/design_plan/wavedrom_render/sdtlb/sdtlb_cam.json5:
//   st0 (请求拍): 组合比较得到命中向量, 当拍用它组合选出 Tag
//   st1         : 命中向量打拍, 组合选出 DATA, 组合出 hit / miss 输出
// 所以 **响应和未命中请求都比请求晚 1 拍**.
//
// 检查项:
//   1. 装填一个段 (PA[47:35]=0x100, PA[34:30]=3..5) 之后, 段内地址命中, 段外不命中;
//   2. 响应晚 1 拍: hit / tag_item / data_item 一起出现, 其它拍 hit 为 0;
//   3. 未命中请求晚 1 拍: en 与 pa 都对得上, 命中的请求不会发出未命中请求;
//   4. 背靠背 (hit / hit / miss / hit) 时响应不串拍;
//   5. cam1 独立跑一遍, 确认两路互不影响;
//   6. 置无效: flush_en 单拍脉冲, 当拍 fill_ready 拉低 (共 2 拍), 下一拍清条目;
//      刷新期间挂起的装填在刷新结束后握手成立, 但只丢不写 (不写 Latch, 也不开装填窗口);
//      刷新期间正要写 TAG Latch 的在途装填同样整个丢弃.
//   7. 连续 N 拍置无效可以流水: 每一笔各自生效, fill_ready 低 N+1 拍.
//   8. 满表淘汰 + 置无效: 被丢的装填不能写坏淘汰目标的 DATA (TAG 没写, DATA 也不能写).
module tb_sdtlb_cam;

    import sdecoder_pkg::*;

    localparam LAT_HIT  = 1;        // 响应延迟
    localparam LAT_MISS = 1;        // 未命中请求延迟

    const logic [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] SEG_HI   = 13'h100;   // PA[47:35]
    const logic [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] OTHER_HI = 13'h200;
    const logic [PA_UP_WIDTH-1:0]               SEG_BASE = 5'd3;      // PA[34:30]
    const logic [PA_UP_WIDTH-1:0]               SEG_END  = 5'd5;

    // 装填内容
    const logic [PA_BASE_WIDTH-1:0]      FILL_PA_BASE      = {SEG_HI, SEG_BASE};
    const logic [PA_UP_WIDTH-1:0]        FILL_PA_UP        = SEG_END;
    const logic [EID_WIDTH-1:0]          FILL_EID          = 11'h123;
    const logic [HANDLE_ID_WIDTH-1:0]    FILL_HANDLE_ID    = 11'h456;
    const logic [HANDLE_VALUE_WIDTH-1:0] FILL_HANDLE_VALUE = 10'h0ab;
    const logic [S_PFN_WIDTH-1:0]        FILL_S_PFN        = 23'h55555;

    // 段内 / 段外地址 (PA[47:35] + PA[34:30] + PA[29:0]=0)
    const logic [PA_WIDTH-1:0] PA_IN  = {SEG_HI,   5'd4, {(PA_WIDTH-PA_BASE_WIDTH){1'b0}}};
    const logic [PA_WIDTH-1:0] PA_IN2 = {SEG_HI,   5'd5, {(PA_WIDTH-PA_BASE_WIDTH){1'b0}}};
    const logic [PA_WIDTH-1:0] PA_OUT = {OTHER_HI, 5'd4, {(PA_WIDTH-PA_BASE_WIDTH){1'b0}}};

    // 期望的 Tag / Data
    const SDTLB_TAG_ITEM_t  EXP_TAG  = '{pa_base: FILL_PA_BASE, pa_up: FILL_PA_UP};
    const SDTLB_DATA_ITEM_t EXP_DATA = '{eid: FILL_EID, handle_id: FILL_HANDLE_ID,
                                             handle_value: FILL_HANDLE_VALUE, s_pfn: FILL_S_PFN};
    // 第二笔装填换个段 (段外地址那一侧的), 这样置无效 (只命中第一段) 不会把它清掉
    const SDTLB_TAG_ITEM_t  EXP_TAG2 = '{pa_base: {OTHER_HI, 5'd3}, pa_up: 5'd5};

    // 满表淘汰用例里 entry 0 的期望值 (第 i 笔装填的 eid / handle_id / s_pfn 都是 i+1)
    const SDTLB_TAG_ITEM_t  EXP_TAG_E0  = '{pa_base: '0, pa_up: '0};
    const SDTLB_DATA_ITEM_t EXP_DATA_E0 = '{eid: 11'h001, handle_id: 11'h001,
                                                 handle_value: 10'h000, s_pfn: 23'h00001};

    logic                       clk;
    logic                       rst_n;

    logic                       cam0_req_valid;
    logic                       cam0_req_ready;
    SDTLB_REQ_ITEM_t            cam0_req_item;
    logic                       cam0_hit_en;
    SDTLB_REQ_ITEM_t            cam0_hit_req_item;
    SDTLB_TAG_ITEM_t            cam0_hit_tag_item;
    SDTLB_DATA_ITEM_t           cam0_hit_data_item;
    logic                       cam0_miss_en;
    SDTLB_REQ_ITEM_t            cam0_miss_item;

    logic                       cam1_req_valid;
    logic                       cam1_req_ready;
    SDTLB_REQ_ITEM_t            cam1_req_item;
    logic                       cam1_hit_en;
    SDTLB_REQ_ITEM_t            cam1_hit_req_item;
    SDTLB_TAG_ITEM_t            cam1_hit_tag_item;
    SDTLB_DATA_ITEM_t           cam1_hit_data_item;
    logic                       cam1_miss_en;
    SDTLB_REQ_ITEM_t            cam1_miss_item;

    logic                       fill_valid;
    logic                       fill_ready;
    SDTLB_TAG_ITEM_t            fill_tag_item;
    SDTLB_DATA_ITEM_t           fill_data_item;

    logic                       flush_en;
    logic                       flush_all;
    logic                       flush_sel;
    logic [PA_BASE_WIDTH-1:0]   flush_sel_pa;

    int unsigned                checks = 0;
    int unsigned                errors = 0;

    // 一拍一条激励, 跑完后再多跑几拍把流水排空
    localparam NSTIM  = 6;
    localparam NCHECK = NSTIM + LAT_HIT + 1;

    logic                stim_en  [NSTIM];
    logic [PA_WIDTH-1:0] stim_pa  [NSTIM];
    logic [REQ_ID_WIDTH-1:0] stim_id [NSTIM];
    logic                stim_hit [NSTIM];      // 期望这一笔命中

    crg_model #(
        .CLK_FREQ ( 100 )                       // 10 ns 周期
    ) u_crg (
        .clk   (clk  ),
        .rst_n (rst_n)
    );

    sdtlb dut (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .cam0_req_ready_en  (1'b1               ),
        .cam0_req_valid     (cam0_req_valid     ),
        .cam0_req_ready     (cam0_req_ready     ),
        .cam0_req_item      (cam0_req_item      ),
        .cam0_hit_en        (cam0_hit_en        ),
        .cam0_hit_req_item  (cam0_hit_req_item  ),
        .cam0_hit_tag_item  (cam0_hit_tag_item  ),
        .cam0_hit_data_item (cam0_hit_data_item ),
        .cam0_miss_en       (cam0_miss_en       ),
        .cam0_miss_item     (cam0_miss_item     ),

        .cam1_req_ready_en  (1'b1               ),
        .cam1_req_valid     (cam1_req_valid     ),
        .cam1_req_ready     (cam1_req_ready     ),
        .cam1_req_item      (cam1_req_item      ),
        .cam1_hit_en        (cam1_hit_en        ),
        .cam1_hit_req_item  (cam1_hit_req_item  ),
        .cam1_hit_tag_item  (cam1_hit_tag_item  ),
        .cam1_hit_data_item (cam1_hit_data_item ),
        .cam1_miss_en       (cam1_miss_en       ),
        .cam1_miss_item     (cam1_miss_item     ),

        .fill_valid         (fill_valid         ),
        .fill_ready         (fill_ready         ),
        .fill_tag_item      (fill_tag_item      ),
        .fill_data_item     (fill_data_item     ),

        .flush_en           (flush_en           ),
        .flush_all          (flush_all          ),
        .flush_sel          (flush_sel          ),
        .flush_sel_pa       (flush_sel_pa       )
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

            // 响应 (晚 1 拍)
            en_v      = (i_hit >= 0) && (i_hit < NSTIM) ? stim_en[i_hit]  : 1'b0;
            exp_hit_v = (i_hit >= 0) && (i_hit < NSTIM) ? stim_hit[i_hit] : 1'b0;
            exp_req_v = '{id: stim_id0(i_hit), pa: stim_pa0(i_hit)};
            if (use_cam1) begin
                chk($sformatf("第 %0d 拍 cam1_hit_en", c), (cam1_hit_en === exp_hit_v));
                chk($sformatf("第 %0d 拍 cam1_hit_req_item", c),
                    (cam1_hit_req_item === exp_req_v));
            end
            else begin
                chk($sformatf("第 %0d 拍 cam0_hit_en", c), (cam0_hit_en === exp_hit_v));
                chk($sformatf("第 %0d 拍 cam0_hit_req_item", c),
                    (cam0_hit_req_item === exp_req_v));
                if (exp_hit_v) begin
                    chk($sformatf("第 %0d 拍 cam0_hit_tag_item", c),  (cam0_hit_tag_item  === EXP_TAG));
                    chk($sformatf("第 %0d 拍 cam0_hit_data_item", c), (cam0_hit_data_item === EXP_DATA));
                end
            end

            // 请求信息 (req_en / req_item) 也要跟到 st1, 和响应同拍
            en_v = (i_hit >= 0) && (i_hit < NSTIM) ? stim_en[i_hit] : 1'b0;
            if (use_cam1) begin
                chk($sformatf("第 %0d 拍 cam1_req_en_st1", c), (dut.cam1_req_en_st1 === en_v));
                chk($sformatf("第 %0d 拍 cam1_req_item_st1", c), (dut.cam1_req_item_st1 === exp_req_v));
            end
            else begin
                chk($sformatf("第 %0d 拍 cam0_req_en_st1", c), (dut.cam0_req_en_st1 === en_v));
                chk($sformatf("第 %0d 拍 cam0_req_item_st1", c), (dut.cam0_req_item_st1 === exp_req_v));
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
                $display("cyc=%0d pa=%h req=%b | st0=%b st1=%b | hit_en=%b | miss_en=%b miss_pa=%h",
                         c, cam0_req_item.pa, cam0_req_valid,
                         dut.cam0_hit_en_st0, dut.cam0_hit_en_st1,
                         cam0_hit_en, cam0_miss_en, cam0_miss_item.pa);
            end

        end
    endtask

    initial begin
        // 复位期间所有输入拉 0
        cam0_req_valid = 1'b0;
        cam0_req_item  = '0;
        cam1_req_valid = 1'b0;
        cam1_req_item  = '0;
        fill_valid     = 1'b0;
        fill_tag_item  = '0;
        fill_data_item = '0;
        flush_en       = 1'b0;
        flush_all      = 1'b0;
        flush_sel      = 1'b0;
        flush_sel_pa   = '0;

        wait (rst_n === 1'b1);
        repeat (2) @(posedge clk);

        // ------------------------------------------------------------------
        // 1) 装填一个段: 请求拍 T+0, T+1 写 TAG Latch, T+2 置 valid, T+3 写 DATA, T+3 起就能查表
        $display("");
        $display("--------------------------------------------------------------");
        $display("装填一个段: PA[47:35]=0x100, PA[34:30]=%0d..%0d", SEG_BASE, SEG_END);
        @(posedge clk);                     // T+0: 发起装填 (空闲, fill_ready 当拍就有效)
        fill_valid <= 1'b1;
        fill_tag_item  <= EXP_TAG;
        fill_data_item <= EXP_DATA;
        @(negedge clk);
        chk("空闲时 fill_ready 立即有效", (fill_ready === 1'b1));
        @(posedge clk);                     // T+1: 装填进流水
        fill_valid <= 1'b0;
        @(negedge clk);
        chk("装填在途 T+1 拍 camN_req_ready 必须为 0", (cam0_req_ready === 1'b0));
        @(posedge clk);
        @(negedge clk);
        chk("装填在途 T+2 拍 camN_req_ready 必须为 0", (cam0_req_ready === 1'b0));
        @(posedge clk);
        @(negedge clk);
        // T+3 拍写 DATA Latch 不影响当拍查表, 所以这一拍就放开 ready
        chk("装填后 T+3 拍 camN_req_ready 放开",      (cam0_req_ready === 1'b1));
        @(posedge clk);
        @(negedge clk);
        chk("装填后条目变成有效", (dut.tag_valid_vector[0] === 1'b1));

        // ------------------------------------------------------------------
        // 2) cam0: 命中 / 命中 / 未命中 / 命中, 背靠背打
        $display("");
        $display("--------------------------------------------------------------");
        $display("cam0 背靠背查表: hit / hit / miss / hit");
        stim_en[0] = 1'b1; stim_pa[0] = PA_IN;   stim_hit[0] = 1'b1; stim_id[0] = REQ_ID_WIDTH'(8'h10);
        stim_en[1] = 1'b1; stim_pa[1] = PA_IN2;  stim_hit[1] = 1'b1;  stim_id[1] = REQ_ID_WIDTH'(8'h11);
        stim_en[2] = 1'b1; stim_pa[2] = PA_OUT;  stim_hit[2] = 1'b0;  stim_id[2] = REQ_ID_WIDTH'(8'h12);
        stim_en[3] = 1'b1; stim_pa[3] = PA_IN;   stim_hit[3] = 1'b1;  stim_id[3] = REQ_ID_WIDTH'(8'h13);
        stim_en[4] = 1'b0; stim_pa[4] = '0;      stim_hit[4] = 1'b0; stim_id[4] = '0;
        stim_en[5] = 1'b0; stim_pa[5] = '0;      stim_hit[5] = 1'b0; stim_id[5] = '0;
        run_cam(.use_cam1(1'b0));

        // ------------------------------------------------------------------
        // 3) cam1 独立跑一遍: 同一个段内地址应该也能命中 (两路共用一个 CAM 阵列)
        $display("");
        $display("--------------------------------------------------------------");
        $display("cam1 独立查表: hit / miss");
        stim_en[0] = 1'b1; stim_pa[0] = PA_IN2;  stim_hit[0] = 1'b1;  stim_id[0] = REQ_ID_WIDTH'(8'h20);
        stim_en[1] = 1'b1; stim_pa[1] = PA_OUT;  stim_hit[1] = 1'b0;  stim_id[1] = REQ_ID_WIDTH'(8'h21);
        stim_en[2] = 1'b0; stim_pa[2] = '0;      stim_hit[2] = 1'b0; stim_id[2] = '0;
        stim_en[3] = 1'b0; stim_pa[3] = '0;      stim_hit[3] = 1'b0; stim_id[3] = '0;
        stim_en[4] = 1'b0; stim_pa[4] = '0;      stim_hit[4] = 1'b0; stim_id[4] = '0;
        stim_en[5] = 1'b0; stim_pa[5] = '0;      stim_hit[5] = 1'b0; stim_id[5] = '0;
        run_cam(.use_cam1(1'b1));

        // ------------------------------------------------------------------
        // 4) 置无效: 空闲时给一拍 flush_en; 当拍参数被锁存、fill_ready 当拍就拉低 (共 2 拍),
        //    下一拍才把命中条目清掉; 刷新期间挂起的装填等刷新结束才握手, 但只丢不写
        $display("");
        $display("--------------------------------------------------------------");
        $display("置无效: 空闲时给一拍 flush_en, 命中条目的 Valid 被拉低");
        @(posedge clk);                     // c: 拉起置无效 (只高一拍), 同拍也发一笔装填 (换个段)
        flush_en     <= 1'b1;
        flush_sel    <= 1'b1;
        flush_sel_pa <= FILL_PA_BASE;
        fill_valid   <= 1'b1;
        fill_tag_item  <= EXP_TAG2;
        fill_data_item <= EXP_DATA;
        @(negedge clk);                     // c: 置无效当拍 fill_ready 就被拉低
        chk("置无效当拍 fill_ready 就拉低",     (fill_ready === 1'b0));
        chk("装填还没进流水",                   (dut.fill_busy_cnt === 2'd0));
        chk("置无效还没生效",                   (dut.tag_valid_vector[0] === 1'b1));
        @(posedge clk);                     // -> c+1: flush_en 撤掉
        flush_en <= 1'b0;
        @(negedge clk);                     // c+1
        chk("占用期间 fill_valid 有效也不收",   (fill_ready === 1'b0));
        chk("置无效第 1 拍还没生效",            (dut.tag_valid_vector[0] === 1'b1));
        @(posedge clk);                     // -> c+2: 置无效生效, 装填这拍被收
        @(negedge clk);                     // c+2
        chk("置无效第 2 拍生效, 条目变无效",    (dut.tag_valid_vector[0] === 1'b0));
        chk("占用结束后 fill_ready 放开",       (fill_ready === 1'b1));
        @(posedge clk);                     // -> c+3: 这笔装填被丢弃, 没进流水
        fill_valid <= 1'b0;
        @(negedge clk);                     // c+3
        chk("刷新期间挂起的装填没进流水",        (dut.fill_busy_cnt === 2'd0));
        chk("被丢弃的装填没有落地",              (dut.tag_valid_vector[0] === 1'b0));
        flush_sel <= 1'b0;

        // 这笔装填被丢弃后条目 0 空着, 而后面的场景都以 "条目 0 有效" 为前提
        // (场景 6 按 0x200 段清条目 0), 所以这里补一笔正常装填把它填回去
        @(posedge clk);
        fill_valid <= 1'b1;
        fill_tag_item  <= EXP_TAG2;
        fill_data_item <= EXP_DATA;
        @(negedge clk);
        chk("补的装填: fill_ready 有效",         (fill_ready === 1'b1));
        @(posedge clk);                     // 握手
        fill_valid <= 1'b0;
        repeat (4) @(posedge clk);          // 等装填流水走完
        @(negedge clk);
        chk("补的装填让条目 0 重新有效",         (dut.tag_valid_vector[0] === 1'b1));

        // ------------------------------------------------------------------
        // 5) 装填在途时给置无效: 置无效那拍在途装填的 TAG 写使能被门掉,
        //    所以这次装填整个被丢弃 (条目一直无效); 置无效的地址不匹配任何条目, 别的条目不受影响
        $display("");
        $display("--------------------------------------------------------------");
        $display("装填在途的置无效: 在途装填被丢弃");
        @(posedge clk);                     // T+0: 发起装填 (进最低空闲条目 1)
        fill_valid <= 1'b1;
        fill_tag_item  <= EXP_TAG;
        fill_data_item <= EXP_DATA;
        @(posedge clk);                     // T+1: 装填在途 (这拍本来要写 TAG), 给一拍置无效
        fill_valid   <= 1'b0;
        flush_en     <= 1'b1;
        flush_sel    <= 1'b1;
        flush_sel_pa <= FILL_PA_BASE;
        @(negedge clk);                     // T+1
        chk("装填请求已经被收下",        (dut.fill_busy_cnt === 2'd1));
        @(posedge clk);                     // -> T+2
        flush_en <= 1'b0;
        @(negedge clk);                     // T+2: 没被丢掉的话该拍 valid 已经置起
        chk("被丢的装填没有把条目置有效", (dut.tag_valid_vector[1] === 1'b0));
        @(posedge clk);                     // -> T+3: 置无效生效
        @(negedge clk);
        chk("被丢的装填仍然无效",        (dut.tag_valid_vector[1] === 1'b0));
        chk("别的条目不受影响",          (dut.tag_valid_vector[0] === 1'b1));
        flush_sel <= 1'b0;

        // ------------------------------------------------------------------
        // 6) 连续 2 拍置无效 (流水): 两笔各自生效; fill_ready 要低 N+1 = 3 拍
        $display("");
        $display("--------------------------------------------------------------");
        $display("连续 2 拍置无效: 两笔都生效, fill_ready 低 3 拍");
        @(posedge clk);                     // 先补一条 0x070 的条目 (落在最低空闲条目 1)
        fill_valid <= 1'b1;
        fill_tag_item  <= '{pa_base: {12'h070, 5'd1}, pa_up: 5'd1};
        fill_data_item <= EXP_DATA;
        @(negedge clk);
        chk("补齐第二条: fill_ready 有效", (fill_ready === 1'b1));
        @(posedge clk);
        fill_valid <= 1'b0;
        repeat (3) @(posedge clk);          // 等它写完
        @(negedge clk);
        chk("两条条目都有效", (dut.tag_valid_vector[0] === 1'b1) && (dut.tag_valid_vector[1] === 1'b1));
        @(posedge clk);                     // c: 第 1 拍置无效 (清条目 0 的 0x200 段)
        flush_en     <= 1'b1;
        flush_sel    <= 1'b1;
        flush_sel_pa <= {OTHER_HI, 5'd4};
        @(negedge clk);                     // c
        chk("连续置无效第 1 拍 fill_ready 拉低", (fill_ready === 1'b0));
        @(posedge clk);                     // c+1: 第 2 拍置无效 (清条目 1 的 0x070 段)
        flush_sel_pa <= {12'h070, 5'd1};
        @(negedge clk);                     // c+1
        chk("连续置无效第 2 拍 fill_ready 仍然低", (fill_ready === 1'b0));
        chk("第 1 笔还没生效",                     (dut.tag_valid_vector[0] === 1'b1));
        @(posedge clk);                     // c+2: 撤掉 flush_en
        flush_en  <= 1'b0;
        flush_sel <= 1'b0;
        @(negedge clk);                     // c+2
        chk("第 1 笔生效, 条目 0 变无效",        (dut.tag_valid_vector[0] === 1'b0));
        chk("第 2 笔还没生效",                   (dut.tag_valid_vector[1] === 1'b1));
        chk("N+1 拍占用还没结束",                (fill_ready === 1'b0));
        @(posedge clk);                     // c+3
        @(negedge clk);                     // c+3
        chk("第 2 笔生效, 条目 1 变无效",        (dut.tag_valid_vector[1] === 1'b0));
        chk("占用结束 fill_ready 放开",          (fill_ready === 1'b1));

        // ------------------------------------------------------------------
        // 7) 满表淘汰 + 置无效: 被丢的装填不能写坏淘汰目标的 DATA
        //    TAG 的写使能被 flush_busy 门掉后, 淘汰目标还是旧映射、tag_valid 也还是 1;
        //    这时 DATA 如果照写, 之后查表就会命中 "旧 TAG + 新 DATA"
        $display("");
        $display("--------------------------------------------------------------");
        $display("满表淘汰 + 置无效: 被丢的装填不能写坏淘汰目标的 DATA");
        @(posedge clk);                     // 连续装填 128 条, 第 i 笔落在 entry i (空闲优先取最低位)
        fill_valid <= 1'b1;
        for (int i = 0; i < SDTLB_ITEM_NUM; i++) begin
            fill_tag_item  <= '{pa_base: {13'(i), 5'd0}, pa_up: 5'd0};
            fill_data_item <= '{eid: 11'(i + 1), handle_id: 11'(i + 1),
                                handle_value: 10'(i), s_pfn: 23'(i + 1)};
            @(posedge clk);
        end
        // 表已经满了, 这一笔会淘汰 entry 0 (轮转指针的初始位置)
        fill_tag_item  <= '{pa_base: {13'h0fff, 5'd0}, pa_up: 5'd0};
        fill_data_item <= '{eid: 11'h7aa, handle_id: 11'h7bb, handle_value: 10'h2aa,
                            s_pfn: 23'h5aa5a};
        @(posedge clk);                     // 上一拍接受了这笔; 这一拍给它一拍不匹配的置无效
        fill_valid   <= 1'b0;
        flush_en     <= 1'b1;
        flush_sel    <= 1'b1;
        flush_sel_pa <= {13'h0ffe, 5'd0};
        @(posedge clk);
        flush_en  <= 1'b0;
        flush_sel <= 1'b0;
        repeat (5) @(posedge clk);          // 等装填 / 置无效流水排空
        @(posedge clk);                     // 查淘汰目标 entry 0 (PA = 0)
        cam0_req_valid <= 1'b1;
        cam0_req_item  <= '{id: REQ_ID_WIDTH'(8'h70), pa: '0};
        @(posedge clk);
        cam0_req_valid <= 1'b0;
        cam0_req_item  <= '0;
        @(negedge clk);
        chk("淘汰目标: 仍然命中旧映射", (cam0_hit_en === 1'b1));
        chk("淘汰目标: TAG 没被改",     (cam0_hit_tag_item  === EXP_TAG_E0));
        chk("淘汰目标: DATA 没被写坏",  (cam0_hit_data_item === EXP_DATA_E0));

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
