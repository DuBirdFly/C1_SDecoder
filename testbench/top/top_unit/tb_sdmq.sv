`default_nettype none

`timescale 1ns/1ps

// sdmq 单元自检 (不使用 UVM): 未命中申请 -> 年龄顺序 -> 弹出 / 发起 Page Walk /
// 置无效 / 将满 的基本流程.
//
// 场景 1: 两路同拍申请, 按年龄 (先写入的更老) 弹出
// 场景 2: 单笔申请 -> 发起 Page Walk -> 合法 PTE 返回 -> 弹出
// 场景 3: 同段两笔申请 -> 一次 Page Walk 的 PTE 同时命中两条 -> 依次弹出
// 场景 4: 非法的 Page Walk 结果 -> 不置 hit, 弹出时带回错误位
// 场景 5: 置无效 (flush_all) -> 条目 flushed -> 照常弹出
// 场景 6: almost_full 门限 (14 / 15 个已用条目) 与弹出后恢复
// 场景 7: 16 条同段占满, 2 个 PW 先后发起但后发起的先返回, pop_ready 恒 1 时按年龄弹出
// 场景 8: mark 在装填握手拍发出, 装填等 ready, 握手后内容正确
// 场景 9: 装填等待期间来 flush -> valid 不撤销, 刷新结束后照常握手 (由 SDTLB 丢弃), 条目按 flushed 弹出
module tb_sdmq;

    import sdecoder_pkg::*;

    localparam CLK_PERIOD_NS = 10;

    // 测试地址: {PA[47:35], PA[34:30], PA[29:0]}
    const logic [PA_WIDTH-1:0] PA_A = {13'h010, 5'd4, 30'h0};
    const logic [PA_WIDTH-1:0] PA_B = {13'h010, 5'd5, 30'h100};   // 与 PA_A 同段
    const logic [PA_WIDTH-1:0] PA_C = {13'h020, 5'd3, 30'h0};

    // 覆盖 PA_A / PA_B 的 PTE 范围: PA[47:35] 相同, PA[34:30] 覆盖 [3, 5]
    const logic [PA_BASE_WIDTH-1:0] PTE_AB_BASE = {13'h010, 5'd3};
    const logic [PA_UP_WIDTH-1:0]   PTE_AB_UP   = 5'd5;

    const logic [REQ_ID_WIDTH-1:0] ID_A = REQ_ID_WIDTH'(8'h10);
    const logic [REQ_ID_WIDTH-1:0] ID_B = REQ_ID_WIDTH'(8'h11);
    const logic [REQ_ID_WIDTH-1:0] ID_C = REQ_ID_WIDTH'(8'h12);

    const logic [SDMQ_RSP_ERR_WIDTH-1:0] ERR_PAGE_FAULT = 5'b0_0001;

    logic                       clk;
    logic                       rst_n;

    logic                       cam0_miss_en;
    SDTLB_REQ_ITEM_t            cam0_miss_item;
    logic                       cam1_miss_en;
    SDTLB_REQ_ITEM_t            cam1_miss_item;

    logic                       almost_full;

    logic                       fill_sdtlb_valid;
    logic                       fill_sdtlb_ready;
    SDTLB_TAG_ITEM_t            fill_sdtlb_tag_item;
    SDTLB_DATA_ITEM_t           fill_sdtlb_data_item;

    logic                       sdmq_pop_valid;
    logic                       sdmq_pop_ready;
    SDMQ_ITEM_t                 sdmq_pop_item;

    logic                       pw_start_valid;
    logic                       pw_start_ready;
    SDPWU_START_t               pw_start_item;

    logic                       pw_finish_valid;
    logic                       pw_finish_ready;
    SDPWU_FINISH_t              pw_finish_item;

    logic                       flush_en;
    logic                       flush_all;
    logic                       flush_sel;
    logic [PA_BASE_WIDTH-1:0]   flush_sel_pa;

    int unsigned checks = 0;
    int unsigned errors = 0;

    // 装填握手统计 (看 fill_sdtlb_valid & fill_sdtlb_ready)
    int                 n_fill;
    SDTLB_TAG_ITEM_t    fill_got_tag_item;
    SDTLB_DATA_ITEM_t   fill_got_data_item;

    // 当前场景号: 场景之间打空拍时停在上一场景号上, 波形上便于定位
    int scenario_num;

    crg_model #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk   (clk  ),
        .rst_n (rst_n)
    );

    sdmq dut (
        .clk                  (clk                  ),
        .rst_n                (rst_n                ),

        .cam0_miss_en         (cam0_miss_en         ),
        .cam0_miss_item       (cam0_miss_item       ),
        .cam1_miss_en         (cam1_miss_en         ),
        .cam1_miss_item       (cam1_miss_item       ),

        .almost_full          (almost_full          ),

        .fill_sdtlb_valid     (fill_sdtlb_valid     ),
        .fill_sdtlb_ready     (fill_sdtlb_ready     ),
        .fill_sdtlb_tag_item  (fill_sdtlb_tag_item  ),
        .fill_sdtlb_data_item (fill_sdtlb_data_item ),

        .sdmq_pop_valid       (sdmq_pop_valid       ),
        .sdmq_pop_ready       (sdmq_pop_ready       ),
        .sdmq_pop_item        (sdmq_pop_item        ),

        .pw_start_valid       (pw_start_valid       ),
        .pw_start_ready       (pw_start_ready       ),
        .pw_start_item        (pw_start_item        ),

        .pw_finish_valid      (pw_finish_valid      ),
        .pw_finish_ready      (pw_finish_ready      ),
        .pw_finish_item       (pw_finish_item       ),

        .flush_en             (flush_en             ),
        .flush_all            (flush_all            ),
        .flush_sel            (flush_sel            ),
        .flush_sel_pa         (flush_sel_pa         )
    );

    // 监视 SDTLB 装填握手: 记握手次数和最近一次的装填内容
    always @(posedge clk) begin
        if ((fill_sdtlb_valid === 1'b1) && (fill_sdtlb_ready === 1'b1)) begin
            n_fill   = n_fill + 1;
            fill_got_tag_item  = fill_sdtlb_tag_item;
            fill_got_data_item = fill_sdtlb_data_item;
        end
    end

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_sdmq, "+all");
        $display("===============================================");
    end
`endif

`ifdef DUMP_SVA
    initial begin
        $display("===============================================");
        $display("Dumping FSDB SVA");
        $fsdbDumpSVA(0, tb_sdmq);
        $display("===============================================");
    end
`endif

    // 超时保护
    initial begin
        #(CLK_PERIOD_NS * 2000);
        $fatal(1, "tb_sdmq 超时");
    end

    task automatic chk(input string name, input logic cond);
        checks++;
        if (!cond) begin
            errors++;
            $display("FAIL %-46s", name);
        end
        else begin
            $display("ok   %-46s", name);
        end
    endtask

    // 等到一个时钟沿, 并让这一沿的寄存器更新落定再返回
    task automatic wait_cycle();
        @(posedge clk);
        #1;
    endtask

    // pop_ready 恒 1: 等 valid 起来那一拍取走弹出的条目
    task automatic do_pop_ready_high(output SDMQ_ITEM_t item);
        do @(posedge clk); while (sdmq_pop_valid !== 1'b1);
        item = sdmq_pop_item;
        #1;                             // 等这一沿的寄存器更新, 后面的检查才看到新值
    endtask

    // 进入下一个场景: 先打 16 拍空拍, 再更新场景号
    task automatic next_scenario(input int n);
        repeat (16) wait_cycle();
        scenario_num = n;
        $display("\n===== 场景 %0d =====", n);
    endtask

    // 造一个 SDPWU 返回的 PTE (handle 字段固定, 其余由调用方给)
    function automatic SDPWU_FINISH_t make_pte(
        input logic [PA_BASE_WIDTH-1:0]      pa_base,
        input logic [PA_UP_WIDTH-1:0]        pa_up,
        input logic [SDMQ_RSP_ERR_WIDTH-1:0] err,
        input logic [EID_WIDTH-1:0]          eid,
        input logic [S_PFN_WIDTH-1:0]        s_pfn
    );
        SDPWU_FINISH_t pte;
        pte                        = '0;
        pte.tag_item.pa_base       = pa_base;
        pte.tag_item.pa_up         = pa_up;
        pte.data_item.eid          = eid;
        pte.data_item.handle_id    = 11'h222;
        pte.data_item.handle_value = 10'h0aa;
        pte.data_item.s_pfn        = s_pfn;
        pte.err                    = err;
        return pte;
    endfunction

    // 按 req_id 找条目号 (找不到返回 -1)
    function automatic int find_item(input logic [REQ_ID_WIDTH-1:0] id);
        find_item = -1;
        for (int i = 0; i < SDMQ_DEPTH; i++) begin
            if (dut.items[i].valid === 1'b1 && dut.items[i].req_item.id === id) begin
                find_item = i;
            end
        end
    endfunction

    // 数一下当前有多少条目 valid
    function automatic int count_valid();
        count_valid = 0;
        for (int i = 0; i < SDMQ_DEPTH; i++) begin
            count_valid += dut.items[i].valid;
        end
    endfunction

    // 申请: 单路 (拉高一拍)
    task automatic do_miss0(
        input logic [PA_WIDTH-1:0]      pa,
        input logic [REQ_ID_WIDTH-1:0]  id
    );
        wait_cycle();
        cam0_miss_en      <= 1'b1;
        cam0_miss_item.pa <= pa;
        cam0_miss_item.id <= id;
        wait_cycle();                   // 这一沿装填
        cam0_miss_en      <= 1'b0;
        cam0_miss_item    <= '0;
    endtask

    // 申请: 两路同拍 (拉高一拍)
    task automatic do_miss_both(
        input logic [PA_WIDTH-1:0]      pa0,
        input logic [REQ_ID_WIDTH-1:0]  id0,
        input logic [PA_WIDTH-1:0]      pa1,
        input logic [REQ_ID_WIDTH-1:0]  id1
    );
        wait_cycle();
        cam0_miss_en      <= 1'b1;
        cam0_miss_item.pa <= pa0;
        cam0_miss_item.id <= id0;
        cam1_miss_en      <= 1'b1;
        cam1_miss_item.pa <= pa1;
        cam1_miss_item.id <= id1;
        wait_cycle();                   // 这一沿装填
        cam0_miss_en      <= 1'b0;
        cam0_miss_item    <= '0;
        cam1_miss_en      <= 1'b0;
        cam1_miss_item    <= '0;
    endtask

    // 弹出: 等 pop_valid 后握手一拍
    task automatic do_pop(output SDMQ_ITEM_t got);
        wait (sdmq_pop_valid === 1'b1);
        got = sdmq_pop_item;
        sdmq_pop_ready <= 1'b1;
        wait_cycle();                   // 这一沿握手, valid 清 0
        sdmq_pop_ready <= 1'b0;
    endtask

    // 发起 Page Walk: PWU 主动拉 valid, 握手当拍取走条目
    task automatic do_pw_start(output SDPWU_START_t got);
        pw_start_valid = 1'b1;         // 阻塞赋值, 当拍即可组合出 pw_start_item
        wait (pw_start_ready === 1'b1);
        #1;                             // 等组合逻辑 (delta 稳定) 后再取边带
        got = pw_start_item;
        wait_cycle();                   // 这一沿握手, 条目 pw_start 置 1
        pw_start_valid = 1'b0;
        wait_cycle();
    endtask

    // Page Walk 返回: 等 sdmq 空闲后拉高一拍, 再等 ctrl 处理完发出标记
    task automatic do_pw_finish(input SDPWU_FINISH_t pte);
        wait (pw_finish_ready === 1'b1);    // ctrl 处理上一笔 PTE 期间 ready 为 0
        wait_cycle();
        pw_finish_item  <= pte;
        pw_finish_valid <= 1'b1;
        wait_cycle();                   // 这一沿握手
        pw_finish_valid <= 1'b0;
        pw_finish_item  <= '0;
        wait (dut.pw_finish_mark_en === 1'b1);  // ctrl 处理完, 这一拍发标记
        wait_cycle();                       // 这一沿标记落进条目
    endtask

    // 按段置无效 (拉高一拍), pa_base 是 PA[47:30]
    task automatic do_flush_sel(input logic [PA_BASE_WIDTH-1:0] pa_base);
        wait_cycle();
        flush_en     <= 1'b1;
        flush_sel    <= 1'b1;
        flush_sel_pa <= pa_base;
        wait_cycle();                   // 这一沿置 flushed
        flush_en     <= 1'b0;
        flush_sel    <= 1'b0;
        flush_sel_pa <= '0;
    endtask

    // 置无效全部条目 (拉高一拍)
    task automatic do_flush_all();
        wait_cycle();
        flush_en  <= 1'b1;
        flush_all <= 1'b1;
        wait_cycle();                   // 这一沿置 flushed
        flush_en  <= 1'b0;
        flush_all <= 1'b0;
    endtask

    SDMQ_ITEM_t     got;
    SDPWU_START_t   start;
    SDPWU_FINISH_t  pte;
    int             idx_a;
    int             idx_b;
    int             idx;
    logic [REQ_ID_WIDTH-1:0] loop_id;
    SDPWU_START_t   start_b;
    int unsigned    n_cnt;
    int unsigned    n_hit;

    initial begin
        cam0_miss_en     = 1'b0;
        cam0_miss_item   = '0;
        cam1_miss_en     = 1'b0;
        cam1_miss_item   = '0;
        sdmq_pop_ready   = 1'b0;
        pw_start_valid   = 1'b0;
        pw_finish_valid  = 1'b0;
        pw_finish_item   = '0;
        fill_sdtlb_ready = 1'b1;        // 默认 SDTLB 总能接收装填
        n_fill           = 0;
        flush_en         = 1'b0;
        flush_all        = 1'b0;
        flush_sel        = 1'b0;
        flush_sel_pa     = '0;

        wait (rst_n === 1'b1);
        repeat (5) wait_cycle();

        do_reset_check();

        next_scenario(1);

        // ====================================================================
        // 场景 1: 两路同拍申请, 先写入的 (cam0, 条目号更小) 更老
        // ====================================================================
        do_miss_both(PA_A, ID_A, PA_B, ID_B);
        idx_a = find_item(ID_A);
        idx_b = find_item(ID_B);
        chk("场景1: 两笔都装填成功",              (idx_a >= 0) && (idx_b >= 0));
        chk("场景1: cam0 落在更小的条目号",       idx_a < idx_b);
        chk("场景1: 2 个条目时 almost_full = 0",  almost_full === 1'b0);
        chk("场景1: 未完成 Page Walk 不能弹出",   sdmq_pop_valid === 1'b0);

        // 置无效后按年龄依次弹出 (先写入的更老)
        do_flush_all();
        wait_cycle();                   // pop_ctrl 寄存一拍
        chk("场景1: flushed 后可弹出",            sdmq_pop_valid === 1'b1);

        do_pop(got);
        chk("场景1: 先弹出更老的 cam0 申请",      got.req_item.id === ID_A);
        chk("场景1: 弹出后该条目 valid = 0",      dut.items[idx_a].valid === 1'b0);

        do_pop(got);
        chk("场景1: 再弹出 cam1 申请",            got.req_item.id === ID_B);

        next_scenario(2);

        // ====================================================================
        // 场景 2: 单笔申请 -> 发起 Page Walk -> 合法 PTE -> 弹出
        // ====================================================================
        do_miss0(PA_A, ID_A);
        idx = find_item(ID_A);

        do_pw_start(start);
        chk("场景2: 启动请求的 pa 正确",          start.pa === PA_A);
        chk("场景2: start 向量 one-hot",          $onehot(start.sdmq_start_vector));
        chk("场景2: start 向量指向该条目",        start.sdmq_start_vector[idx] === 1'b1);
        chk("场景2: 条目 pw_start 置 1",          dut.items[idx].pw_start === 1'b1);
        chk("场景2: 在途时不能弹出",              sdmq_pop_valid === 1'b0);

        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, '0, 11'h111, 23'h01000);
        pte.sdmq_start_vector = start.sdmq_start_vector;
        do_pw_finish(pte);
        chk("场景2: pw_finish 置 1",              dut.items[idx].pw_finish === 1'b1);
        chk("场景2: pte_hit 置 1",          dut.items[idx].pte_hit === 1'b1);
        chk("场景2: 写入 PTE 数据",               dut.items[idx].data_item.s_pfn === 23'h01000);
        wait_cycle();                   // pop_ctrl 寄存一拍
        chk("场景2: 完成后可弹出",                sdmq_pop_valid === 1'b1);

        do_pop(got);
        chk("场景2: 弹出的 id 正确",              got.req_item.id === ID_A);
        chk("场景2: 弹出的条目带命中标记",        got.pte_hit === 1'b1);
        chk("场景2: 弹出的条目带 PTE 数据",       got.data_item.s_pfn === 23'h01000);

        next_scenario(3);

        // ====================================================================
        // 场景 3: 同段两笔申请, 一次 Page Walk 的 PTE 同时命中两条
        // ====================================================================
        do_miss_both(PA_A, ID_A, PA_B, ID_B);
        idx_a = find_item(ID_A);
        idx_b = find_item(ID_B);

        do_pw_start(start);
        chk("场景3: 发起的是更老的那条",          start.sdmq_start_vector[idx_a] === 1'b1);
        chk("场景3: start 向量只选一条",          start.sdmq_start_vector[idx_b] === 1'b0);

        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, '0, 11'h222, 23'h02000);
        pte.sdmq_start_vector = start.sdmq_start_vector;
        do_pw_finish(pte);
        chk("场景3: 两条都被 PTE 命中",           (dut.items[idx_a].pte_hit === 1'b1) &&
                                                  (dut.items[idx_b].pte_hit === 1'b1));
        chk("场景3: 后面的条目也写入 PTE 数据",   dut.items[idx_b].data_item.s_pfn === 23'h02000);

        do_pop(got);
        chk("场景3: 先弹出更老的",                got.req_item.id === ID_A);
        do_pop(got);
        chk("场景3: 再弹出年轻的",                got.req_item.id === ID_B);

        next_scenario(4);

        // ====================================================================
        // 场景 4: 非法的 Page Walk 结果 -> 不置 hit, 弹出带回错误位
        // ====================================================================
        do_miss0(PA_C, ID_C);
        idx = find_item(ID_C);

        do_pw_start(start);
        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, ERR_PAGE_FAULT, 11'h333, 23'h03000);
        pte.sdmq_start_vector = start.sdmq_start_vector;
        do_pw_finish(pte);
        chk("场景4: 非法 PTE 不置 pte_hit", dut.items[idx].pte_hit === 1'b0);
        chk("场景4: 非法 PTE 仍置 pw_finish",     dut.items[idx].pw_finish === 1'b1);
        chk("场景4: 条目带回错误位",              dut.items[idx].pw_err !== '0);

        do_pop(got);
        chk("场景4: 弹出的条目带错误位",          got.pw_err !== '0);
        chk("场景4: 弹出的条目没有命中",          got.pte_hit === 1'b0);

        next_scenario(5);

        // ====================================================================
        // 场景 5: 按段置无效 (flush_sel) 只刷命中的段, flush_all 刷全部
        // ====================================================================
        do_miss_both(PA_A, ID_A, PA_C, ID_C);
        idx_a = find_item(ID_A);
        idx   = find_item(ID_C);

        do_flush_sel(PA_A[PA_WIDTH-1:PA_BASE_LSB]);
        chk("场景5: 命中段的条目被标记 flushed",  dut.items[idx_a].flushed === 1'b1);
        chk("场景5: 不同段的条目不受影响",        dut.items[idx].flushed === 1'b0);
        wait_cycle();                   // pop_ctrl 寄存一拍
        chk("场景5: 只有 flushed 的条目可弹出",   sdmq_pop_valid === 1'b1);

        do_pop(got);
        chk("场景5: 弹出的是被刷的条目",          got.req_item.id === ID_A);
        chk("场景5: 弹出的条目带 flushed",        got.flushed === 1'b1);

        do_flush_all();
        do_pop(got);
        chk("场景5: flush_all 后另一条也可弹出",    got.req_item.id === ID_C);

        next_scenario(6);

        // ====================================================================
        // 场景 6: almost_full 门限
        // ====================================================================
        for (int i = 0; i < 14; i++) begin
            loop_id = REQ_ID_WIDTH'(8'h40) + i[REQ_ID_WIDTH-1:0];
            do_miss0(PA_A, loop_id);
        end
        wait_cycle();                   // 等第 14 笔申请落进 used_cnt, 再采样 almost_full
        chk("场景6: 14 个已用时 almost_full = 0", almost_full === 1'b0);

        do_miss0(PA_A, REQ_ID_WIDTH'(8'h4e));
        chk("场景6: 15 个已用时 almost_full = 1", almost_full === 1'b1);

        do_flush_all();
        do_pop(got);
        chk("场景6: 弹出 1 个后 almost_full = 0", almost_full === 1'b0);

        next_scenario(7);

        // ====================================================================
        // 场景 7: 16 条同段占满, 2 个 PW 先后发起, 后发起的先返回
        //         假设外面能拍拍接收 (sdmq_pop_ready 恒 1)
        // ====================================================================
        // 外面一直能接收 (pop_ready 恒 1); pop_ctrl 每 2 拍给出 1 条
        sdmq_pop_ready = 1'b1;

        // 清掉前面场景的残留 (等条目全部弹空)
        while (count_valid() != 0) wait_cycle();
        repeat (8) wait_cycle();                        // 再额外空等 8 拍

        // 16 拍连续 cam1 申请, 每拍 1 条, 全部落在 PA_A 所在的段 (1 个 PTE 一波带走)
        // cam1 从高往低找空闲条目, 所以先写进去的是条目号大的 (idx15 最老)
        for (int c = 0; c < SDMQ_DEPTH; c++) begin
            cam1_miss_en      <= 1'b1;
            cam1_miss_item.pa <= PA_A;
            cam1_miss_item.id <= REQ_ID_WIDTH'(8'h20) + c[REQ_ID_WIDTH-1:0];
            wait_cycle();                   // 这一沿装填
        end
        cam1_miss_en   <= 1'b0;
        cam1_miss_item <= '0;
        wait_cycle();

        n_cnt = 0;
        for (int i = 0; i < SDMQ_DEPTH; i++) begin
            n_cnt += dut.items[i].valid;
        end
        chk("场景7: 16 个条目都装填成功",      n_cnt == 16);
        chk("场景7: 占满后 almost_full = 1",   almost_full === 1'b1);

        idx_a = find_item(REQ_ID_WIDTH'(8'h20));       // 最老: 第 1 拍写进去的
        idx_b = find_item(REQ_ID_WIDTH'(8'h21));       // 次老: 第 2 拍写进去的
        chk("场景7: cam1 从高往低找空闲条目",  (idx_a === (SDMQ_DEPTH - 1)) && (idx_b === (SDMQ_DEPTH - 2)));

        // 连续 2 拍 pw_start_valid (2 个状态机), 依次取走最老 / 次老
        pw_start_valid = 1'b1;
        #1;
        start = pw_start_item;
        wait_cycle();
        #1;
        start_b = pw_start_item;
        wait_cycle();
        pw_start_valid = 1'b0;
        wait_cycle();

        chk("场景7: 第 1 拍取走最老的条目",    start.sdmq_start_vector === (SDMQ_DEPTH'(1) << idx_a));
        chk("场景7: 第 2 拍取走次老的条目",    start_b.sdmq_start_vector === (SDMQ_DEPTH'(1) << idx_b));
        chk("场景7: 两次发起的 pa 正确",       (start.pa === PA_A) && (start_b.pa === PA_A));
        chk("场景7: 没有 PTE 返回前不能弹出",  sdmq_pop_valid === 1'b0);

        // 后发起 PW 的条目 (idx_b) 先返回: 只有它自己 pw_finish, 最老的 idx_a 还在途
        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, '0, 11'h222, 23'h02000);
        pte.sdmq_start_vector = start_b.sdmq_start_vector;
        do_pw_finish(pte);
        wait_cycle();                   // pop_ctrl 寄存一拍

        n_hit = 0;
        for (int i = 0; i < SDMQ_DEPTH; i++) begin
            n_hit += dut.items[i].pte_hit;
        end
        chk("场景7: 先返回的是次老条目",       dut.items[idx_b].pw_finish === 1'b1);
        chk("场景7: 最老条目仍在途",           dut.items[idx_a].pw_finish === 1'b0);
        chk("场景7: 16 条都被这个 PTE 命中",   n_hit == 16);
        chk("场景7: 有可弹条目",               sdmq_pop_valid === 1'b1);

        // 在途的最老条目不能被弹, 其余 15 条按年龄依次被取走 (idx1 .. idx15)
        for (int i = 0; i < 15; i++) begin
            do_pop_ready_high(got);
            chk($sformatf("场景7: 第 %0d 个弹出的条目按年龄", i + 1), got.req_item.id === (REQ_ID_WIDTH'(8'h21) + i[REQ_ID_WIDTH-1:0]));
        end
        sdmq_pop_ready = 1'b0;              // 15 条弹完后把 ready 拉低
        chk("场景7: 可弹的 15 条弹完后 pop_valid = 0", sdmq_pop_valid === 1'b0);

        // 先发起 PW 的最老条目这时才返回 (两个 pw 里它第二个完成)
        pte.sdmq_start_vector = start.sdmq_start_vector;
        do_pw_finish(pte);
        wait_cycle();                       // pop_ctrl 装进这条

        chk("场景7: 最老条目这时才完成",       dut.items[idx_a].pw_finish === 1'b1);
        chk("场景7: 最老条目变为可弹出",       sdmq_pop_valid === 1'b1);

        // ready 保持低 8 拍: 期间 pop_valid / pop_item 都不能变
        got = sdmq_pop_item;
        repeat (8) wait_cycle();
        chk("场景7: ready 低 8 拍里 pop_item 不变",   sdmq_pop_item === got);
        chk("场景7: ready 低 8 拍里 pop_valid 保持 1", sdmq_pop_valid === 1'b1);
        chk("场景7: 待弹出的是最老的 idx0",           got.req_item.id === REQ_ID_WIDTH'(8'h20));

        // ready 拉高一拍, 这一拍把它取走
        sdmq_pop_ready = 1'b1;
        wait_cycle();
        sdmq_pop_ready = 1'b0;
        chk("场景7: 一拍 ready 取走最老的 idx0",      (dut.items[idx_a].valid === 1'b0) && (sdmq_pop_valid === 1'b0));
        chk("场景7: 全部弹出后 almost_full = 0",      almost_full === 1'b0);

        next_scenario(8);

        // ====================================================================
        // 场景 8: mark 在装填握手拍发出, 装填等 ready, 握手后内容正确
        // ====================================================================
        fill_sdtlb_ready = 1'b0;            // 模拟 SDTLB 暂时不能装填
        do_miss0(PA_A, ID_A);
        idx = find_item(ID_A);
        do_pw_start(start);

        n_fill = 0;
        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, '0, 11'h444, 23'h04000);
        pte.sdmq_start_vector = start.sdmq_start_vector;

        wait_cycle();
        pw_finish_item  <= pte;
        pw_finish_valid <= 1'b1;
        wait_cycle();                       // 这一沿 PTE 握手, 进入 S_FILL
        pw_finish_valid <= 1'b0;
        pw_finish_item  <= '0;

        chk("场景8: 装填等待时 fill_sdtlb_valid = 1", fill_sdtlb_valid === 1'b1);
        chk("场景8: 装填等待时 mark_en = 0",          dut.pw_finish_mark_en === 1'b0);
        chk("场景8: 装填等待时 pw_finish_ready = 0",  pw_finish_ready === 1'b0);
        chk("场景8: 装填还没握手还没标记",            dut.items[idx].pw_finish === 1'b0);

        repeat (2) wait_cycle();
        chk("场景8: 等 2 拍仍在等装填",               fill_sdtlb_valid === 1'b1);
        chk("场景8: 等 2 拍 mark_en 仍为 0",          dut.pw_finish_mark_en === 1'b0);
        chk("场景8: 等 2 拍条目仍没标记",             dut.items[idx].pw_finish === 1'b0);

        fill_sdtlb_ready = 1'b1;            // 放开, 下一沿握手
        #1;
        chk("场景8: mark_en 在装填握手拍发出",        dut.pw_finish_mark_en === 1'b1);
        chk("场景8: 握手拍 fill_sdtlb_valid 仍为 1",  fill_sdtlb_valid === 1'b1);
        wait_cycle();                       // 这一沿装填握手
        chk("场景8: 握手后 fill_sdtlb_valid 落下",    fill_sdtlb_valid === 1'b0);
        chk("场景8: 握手后 mark_en 落下",             dut.pw_finish_mark_en === 1'b0);

        chk("场景8: 只装填了一次",                    n_fill == 1);
        chk("场景8: 装填 pa_base 正确",               fill_got_tag_item.pa_base === PTE_AB_BASE);
        chk("场景8: 装填 pa_up 正确",                 fill_got_tag_item.pa_up === PTE_AB_UP);
        chk("场景8: 装填 eid 正确",                   fill_got_data_item.eid === 11'h444);
        chk("场景8: 装填 handle_id 正确",              fill_got_data_item.handle_id === 11'h222);
        chk("场景8: 装填 handle_value 正确",           fill_got_data_item.handle_value === 10'h0aa);
        chk("场景8: 装填 s_pfn 正确",                 fill_got_data_item.s_pfn === 23'h04000);
        chk("场景8: 条目已标记完成",                  dut.items[idx].pw_finish === 1'b1);
        chk("场景8: 条目被 PTE 命中",                 dut.items[idx].pte_hit === 1'b1);

        wait_cycle();                       // pop_ctrl 寄存一拍
        do_pop(got);
        chk("场景8: 弹出的 id 正确",                  got.req_item.id === ID_A);

        next_scenario(9);

        // ====================================================================
        // 场景 9: 装填等待期间来 flush -> valid 不撤销, 刷新结束后照常握手
        //   (真正的丢弃在 SDTLB 里做, 这里只看 SDMQ 的接口行为), 按 flushed 弹出
        // ====================================================================
        fill_sdtlb_ready = 1'b0;            // 让 ctrl 停在 FILL 等装填
        do_miss0(PA_A, ID_A);
        idx = find_item(ID_A);
        do_pw_start(start);

        n_fill = 0;
        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, '0, 11'h555, 23'h05000);
        pte.sdmq_start_vector = start.sdmq_start_vector;

        wait_cycle();
        pw_finish_item  <= pte;
        pw_finish_valid <= 1'b1;
        wait_cycle();                       // PTE 握手, 进入 S_FILL
        pw_finish_valid <= 1'b0;
        pw_finish_item  <= '0;

        wait_cycle();                       // 装填 valid 拉高, 等 ready
        chk("场景9: 装填等待时 fill_sdtlb_valid = 1", fill_sdtlb_valid === 1'b1);
        chk("场景9: 装填等待时 mark_en = 0",          dut.pw_finish_mark_en === 1'b0);

        do_flush_sel(PA_A[PA_WIDTH-1:PA_BASE_LSB]);   // 等待期间刷新这个段
        chk("场景9: flush 后 valid 不撤销",           fill_sdtlb_valid === 1'b1);
        chk("场景9: flush 后 mark 仍未发",            dut.pw_finish_mark_en === 1'b0);
        chk("场景9: 条目被标记 flushed",              dut.items[idx].flushed === 1'b1);

        fill_sdtlb_ready = 1'b1;            // 刷新结束, 下一沿握手 (SDTLB 那边会丢弃, 这里只看握手)
        #1;
        chk("场景9: mark_en 在装填握手拍发出",        dut.pw_finish_mark_en === 1'b1);
        wait_cycle();                       // 这一沿装填握手
        chk("场景9: 握手成立, 装填一次",              n_fill == 1);
        chk("场景9: 装填内容取锁存的 PTE",            (fill_got_data_item.eid === 11'h555) &&
                                                      (fill_got_data_item.s_pfn === 23'h05000));
        chk("场景9: 握手后 valid 落下",               fill_sdtlb_valid === 1'b0);
        chk("场景9: 仍然标记 pw_finish",              dut.items[idx].pw_finish === 1'b1);

        wait_cycle();                       // pop_ctrl 寄存一拍
        do_pop(got);
        chk("场景9: 弹出带 flushed",                  got.flushed === 1'b1);

        next_scenario(10);

        // ====================================================================
        // 场景 10: 刷新与申请同拍 (申请在先, 刷新在后) -> 命中刷新的新条目直接 flushed
        //   flush_sel_pa 故意取 PA[34:30] 与请求不同的段内地址, 验证刷新按 32GB 段匹配
        // ====================================================================
        wait_cycle();
        cam0_miss_en      <= 1'b1;
        cam0_miss_item.pa <= PA_A;
        cam0_miss_item.id <= REQ_ID_WIDTH'(8'h30);
        cam1_miss_en      <= 1'b1;
        cam1_miss_item.pa <= PA_C;
        cam1_miss_item.id <= REQ_ID_WIDTH'(8'h31);
        flush_en          <= 1'b1;
        flush_sel         <= 1'b1;
        flush_sel_pa      <= {PA_A[PA_WIDTH-1:PA_HIGH_LSB], 5'd0};
        wait_cycle();                       // 这一沿申请与刷新同时生效
        cam0_miss_en      <= 1'b0;
        cam0_miss_item    <= '0;
        cam1_miss_en      <= 1'b0;
        cam1_miss_item    <= '0;
        flush_en          <= 1'b0;
        flush_sel         <= 1'b0;
        flush_sel_pa      <= '0;

        idx_a = find_item(REQ_ID_WIDTH'(8'h30));
        idx   = find_item(REQ_ID_WIDTH'(8'h31));
        chk("场景10: 两笔申请都装填成功",         (idx_a >= 0) && (idx >= 0));
        chk("场景10: 命中段的新申请直接 flushed", dut.items[idx_a].flushed === 1'b1);
        chk("场景10: 不同段的申请不受刷新影响",   dut.items[idx].flushed === 1'b0);

        wait_cycle();                       // pop_ctrl 寄存一拍
        chk("场景10: 刷新条目可弹出",             sdmq_pop_valid === 1'b1);
        do_pop(got);
        chk("场景10: 先弹出被刷新的更老条目",     got.req_item.id === REQ_ID_WIDTH'(8'h30));
        chk("场景10: 弹出的条目带 flushed",       got.flushed === 1'b1);

        do_flush_all();
        do_pop(got);
        chk("场景10: 另一条也按 flushed 弹出",    (got.req_item.id === REQ_ID_WIDTH'(8'h31)) && (got.flushed === 1'b1));

        next_scenario(11);

        // ====================================================================
        // 场景 11: PTE 标记当拍恰好有新的 in-flight apply
        //   新申请也参与本次 PTE 命中, 直接带 pte_hit 和 PTE 数据, 不再发起 Page Walk
        // ====================================================================
        fill_sdtlb_ready = 1'b1;
        do_miss0(PA_A, REQ_ID_WIDTH'(8'h40));
        do_pw_start(start);

        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, '0, 11'h666, 23'h06000);
        pte.sdmq_start_vector = start.sdmq_start_vector;

        wait (pw_finish_ready === 1'b1);
        wait_cycle();
        pw_finish_item  <= pte;
        pw_finish_valid <= 1'b1;
        wait_cycle();                       // PTE 握手, 进入 S_FILL, 本拍 mark_en = 1
        pw_finish_valid <= 1'b0;
        pw_finish_item  <= '0;

        cam0_miss_en      <= 1'b1;
        cam0_miss_item.pa <= PA_A;
        cam0_miss_item.id <= REQ_ID_WIDTH'(8'h41);
        wait_cycle();                       // 这一沿 PTE 标记与新申请同时生效
        cam0_miss_en   <= 1'b0;
        cam0_miss_item <= '0;

        idx = find_item(REQ_ID_WIDTH'(8'h41));
        chk("场景11: 当拍申请装填成功",            idx >= 0);
        chk("场景11: 新申请被当拍 PTE 命中",       dut.items[idx].pte_hit === 1'b1);
        chk("场景11: 新申请写入 PTE 数据",         dut.items[idx].data_item.s_pfn === 23'h06000);
        chk("场景11: 新申请不发起 Page Walk",      (dut.items[idx].pw_start === 1'b0) &&
                                                  (dut.items[idx].pw_finish === 1'b0));

        wait_cycle();                       // pop_ctrl 寄存一拍
        do_pop(got);
        chk("场景11: 先弹出更老的发起条目",        got.req_item.id === REQ_ID_WIDTH'(8'h40));
        do_pop(got);
        chk("场景11: 再弹出被命中的新申请",        got.req_item.id === REQ_ID_WIDTH'(8'h41));
        chk("场景11: 新申请带 hit 与 PTE 数据",    (got.pte_hit === 1'b1) &&
                                                  (got.data_item.s_pfn === 23'h06000));

        repeat (2) wait_cycle();            // 排空流水, 免得断言在仿真结束前还挂着

        $display("\n%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "sdmq 单元自检失败: %0d 条", errors);
        end
        $finish;
    end

    // 复位后的基本状态
    task automatic do_reset_check();
        chk("复位后 pop_valid = 0",        sdmq_pop_valid === 1'b0);
        chk("复位后 almost_full = 0",      almost_full === 1'b0);
        chk("复位后 pw_start_ready = 0",  pw_start_ready === 1'b0);
        chk("复位后 fill_sdtlb_valid = 0",  fill_sdtlb_valid === 1'b0);
        chk("复位后 pw_finish_ready = 1",  pw_finish_ready === 1'b1);
    endtask

endmodule

`default_nettype wire
