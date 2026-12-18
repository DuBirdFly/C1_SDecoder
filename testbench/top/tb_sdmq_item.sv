`default_nettype none

`timescale 1ns/1ps

// sdmq_item 单元自检 (不使用 UVM): 申请 -> Page Walk -> 弹出 的基本访问流程.
//
// 场景 1: 自己发起并完成 Page Walk, 返回合法 PTE -> 弹出
// 场景 2: 在途时收到非法的其他 Page Walk 返回 (不置 hit) -> 自己完成 -> 弹出
// 场景 3: 在途时依次收到 非法 / 合法不命中 / 合法命中 / 合法不命中 的其他返回,
//         自己完成返回合法 PTE -> 弹出
// 场景 4 (补充): 条目没有发起过 Page Walk, 被别人的合法 PTE 命中 -> 提前弹出
module tb_sdmq_item;

    import sdecoder_pkg::*;

    localparam int unsigned CLK_PERIOD_NS = 10;

    // 测试地址: {PA[47:35], PA[34:30], PA[29:0]}
    localparam logic [PA_WIDTH-1:0]     PA_A = {13'h010, 5'd4, 30'h0};
    localparam logic [REQ_ID_WIDTH-1:0] ID_A = REQ_ID_WIDTH'(8'h10);

    // 命中 PA_A 的 PTE 范围: PA[47:35] 相同, PA[34:30] 落在 [3, 4]
    localparam logic [PA_BASE_WIDTH-1:0] PTE_HIT_BASE  = {13'h010, 5'd3};
    localparam logic [PA_UP_WIDTH-1:0]   PTE_HIT_UP    = 5'd4;
    // 不命中 PA_A 的 PTE 范围: 段高位不同
    localparam logic [PA_BASE_WIDTH-1:0] PTE_MISS_BASE = {13'h020, 5'd3};
    localparam logic [PA_UP_WIDTH-1:0]   PTE_MISS_UP   = 5'd4;

    // 非法 PTE 的错误位: page_fault
    localparam logic [SDMQ_RSP_ERR_WIDTH-1:0] ERR_PAGE_FAULT = 5'b0_0001;

    logic                       clk;
    logic                       rst_n;

    logic                       apply_en;
    logic                       apply_flushed;
    logic                       apply_pw_finish_hit;
    SDTLB_REQ_ITEM_t            apply_item;

    logic                       pop_valid;
    logic                       pop_ready;

    logic                       pw_start_ready;
    logic                       pw_start_valid;

    logic                       pw_finish_mark_en;
    logic                       pw_finish_mark_self;
    SDPWU_FINISH_t              pw_finish_mark_item;

    logic                       flush_en;
    logic                       flush_all;
    logic                       flush_sel;
    logic [PA_BASE_WIDTH-1:0]   flush_sel_pa;

    SDMQ_ITEM_t                 item;

    int unsigned checks = 0;
    int unsigned errors = 0;

    crg #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk     (clk      ),
        .rst_n   (rst_n    )
    );

    sdmq_item dut (
        .clk             (clk             ),
        .rst_n           (rst_n           ),

        .apply_en             (apply_en             ),
        .apply_flushed        (apply_flushed        ),
        .apply_pw_finish_hit  (apply_pw_finish_hit  ),
        .apply_item           (apply_item           ),

        .pop_valid       (pop_valid       ),
        .pop_ready       (pop_ready       ),

        .pw_start_ready  (pw_start_ready  ),
        .pw_start_valid  (pw_start_valid  ),

        .pw_finish_mark_en    (pw_finish_mark_en    ),
        .pw_finish_mark_self  (pw_finish_mark_self  ),
        .pw_finish_mark_item  (pw_finish_mark_item  ),

        .flush_en        (flush_en        ),
        .flush_all       (flush_all       ),
        .flush_sel       (flush_sel       ),
        .flush_sel_pa    (flush_sel_pa    ),

        .item            (item            )
    );

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_sdmq_item, "+all");
        $display("===============================================");
    end
`endif

`ifdef DUMP_SVA
    initial begin
        $display("===============================================");
        $display("Dumping FSDB SVA");
        $fsdbDumpSVA(0, tb_sdmq_item);
        $display("===============================================");
    end
`endif

    // 超时保护
    initial begin
        #(CLK_PERIOD_NS * 1000);
        $fatal(1, "tb_sdmq_item 超时");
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

    // 造一个 SDPWU 返回的 PTE (handle 字段固定, 其余由调用方给)
    function automatic SDPWU_FINISH_t make_pte(
        input logic [PA_BASE_WIDTH-1:0]     pa_base,
        input logic [PA_UP_WIDTH-1:0]       pa_up,
        input logic [SDMQ_RSP_ERR_WIDTH-1:0] err,
        input logic [EID_WIDTH-1:0]         eid,
        input logic [S_PFN_WIDTH-1:0]       s_pfn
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

    // 申请一条目 (拉高一拍); 申请当拍条目必须无效
    task automatic do_apply(
        input logic [PA_WIDTH-1:0]      pa,
        input logic [REQ_ID_WIDTH-1:0]  id,
        input logic                     flushed = 1'b0
    );
        wait_cycle();
        apply_en             <= 1'b1;
        apply_flushed        <= flushed;
        apply_pw_finish_hit  <= 1'b0;
        apply_item.pa        <= pa;
        apply_item.id        <= id;
        flush_en             <= flushed;
        flush_all            <= flushed;
        wait_cycle();                   // 这一沿写条目
        apply_en             <= 1'b0;
        apply_flushed        <= 1'b0;
        apply_pw_finish_hit  <= 1'b0;
        flush_en             <= 1'b0;
        flush_all            <= 1'b0;
    endtask

    // 发起 Page Walk: 等条目给出 pw_start_ready 后, 给单拍 pw_start_valid (模拟顶层握手成功)
    task automatic do_pw_start();
        wait (pw_start_ready === 1'b1);
        pw_start_valid <= 1'b1;
        wait_cycle();                   // 这一沿置 pw_start
        pw_start_valid <= 1'b0;
    endtask

    // 来一个 Page Walk 的返回 (拉高一拍)
    task automatic do_pw_finish(
        input logic          self,
        input SDPWU_FINISH_t pte
    );
        wait_cycle();
        pw_finish_mark_item <= pte;
        pw_finish_mark_self <= self;
        pw_finish_mark_en   <= 1'b1;
        wait_cycle();                   // 这一沿写条目
        pw_finish_mark_en   <= 1'b0;
        pw_finish_mark_self <= 1'b0;
        // 清成不命中, 避免条目无效时 pw_finish_match 引起断言误报
        pw_finish_mark_item <= make_pte('0, '0, '0, '0, '0);
    endtask

    // 等 pop_valid 后握手一拍 (条目在下一拍清 valid)
    task automatic do_pop();
        wait (pop_valid === 1'b1);
        pop_ready <= 1'b1;
        wait_cycle();                   // 这一沿握手, valid 清 0
        pop_ready <= 1'b0;
    endtask

    initial begin
        apply_en            = 1'b0;
        apply_flushed       = 1'b0;
        apply_pw_finish_hit = 1'b0;
        apply_item          = '0;
        pop_ready           = 1'b0;
        pw_start_valid      = 1'b0;
        pw_finish_mark_en   = 1'b0;
        pw_finish_mark_self = 1'b0;
        pw_finish_mark_item = '0;
        flush_en            = 1'b0;
        flush_all           = 1'b0;
        flush_sel           = 1'b0;
        flush_sel_pa        = '0;

        wait (rst_n === 1'b1);
        repeat (5) wait_cycle();

        // ====================================================================
        // 场景 1: 申请 -> 开始 Page Walk -> 自己返回合法 PTE -> 弹出
        // ====================================================================
        do_apply(PA_A, ID_A);
        chk("场景1: 申请后 valid = 1",           item.valid === 1'b1);
        chk("场景1: 申请后 req_pa 正确",         item.req_pa === PA_A);
        chk("场景1: 申请后 req_id 正确",         item.req_id === ID_A);
        chk("场景1: 申请后 pw_start = 0",        item.pw_start === 1'b0);
        chk("场景1: 申请后 pw_finish = 0",       item.pw_finish === 1'b0);
        chk("场景1: 申请后 pw_finish_hit = 0",   item.pw_finish_hit === 1'b0);
        chk("场景1: 申请后 pop_valid = 0",       pop_valid === 1'b0);
        chk("场景1: 申请后 pw_start_ready = 1", pw_start_ready === 1'b1);

        do_pw_start();
        chk("场景1: pw_start = 1",               item.pw_start === 1'b1);
        chk("场景1: 发起后 pw_start_ready = 0", pw_start_ready === 1'b0);
        chk("场景1: 在途时 pop_valid = 0",       pop_valid === 1'b0);

        do_pw_finish(1'b1, make_pte(PTE_HIT_BASE, PTE_HIT_UP, '0, 11'h111, 23'h01000));
        chk("场景1: pw_finish = 1",              item.pw_finish === 1'b1);
        chk("场景1: pw_finish_hit = 1",          item.pw_finish_hit === 1'b1);
        chk("场景1: 写入 PTE 的 pa_base",        item.pw_pa_base === PTE_HIT_BASE);
        chk("场景1: 写入 PTE 的 eid",            item.pw_eid === 11'h111);
        chk("场景1: 写入 PTE 的 s_pfn",          item.pw_s_pfn === 23'h01000);
        chk("场景1: 写入 PTE 的 err = 0",        item.pw_err === '0);
        chk("场景1: 完成后 pop_valid = 1",       pop_valid === 1'b1);
        chk("场景1: 弹出前 valid 仍为 1",        item.valid === 1'b1);

        do_pop();
        chk("场景1: 弹出后 valid = 0",           item.valid === 1'b0);
        chk("场景1: 弹出后 pop_valid = 0",       pop_valid === 1'b0);

        // ====================================================================
        // 场景 2: 在途时收到非法的其他 Page Walk 返回 -> 自己完成 -> 弹出
        // ====================================================================
        do_apply(PA_A, ID_A);
        do_pw_start();
        chk("场景2: 在途 pop_valid = 0",         pop_valid === 1'b0);
        chk("场景2: 在途 pw_start_ready = 0",   pw_start_ready === 1'b0);

        do_pw_finish(1'b0, make_pte(PTE_HIT_BASE, PTE_HIT_UP, ERR_PAGE_FAULT, 11'h0aa, 23'h02000));
        chk("场景2: 非法返回不置 pw_finish_hit", item.pw_finish_hit === 1'b0);
        chk("场景2: 非法返回不置 pw_finish",     item.pw_finish === 1'b0);
        chk("场景2: 仍在途 pop_valid = 0",       pop_valid === 1'b0);

        do_pw_finish(1'b1, make_pte(PTE_HIT_BASE, PTE_HIT_UP, '0, 11'h111, 23'h01000));
        chk("场景2: 自己完成 pw_finish = 1",     item.pw_finish === 1'b1);
        chk("场景2: 自己完成 pw_finish_hit = 1", item.pw_finish_hit === 1'b1);
        chk("场景2: 弹出条件满足",               pop_valid === 1'b1);

        do_pop();
        chk("场景2: 弹出后 valid = 0",           item.valid === 1'b0);

        // ====================================================================
        // 场景 3: 在途时收到一串其他 Page Walk 的返回, 自己完成后再弹出
        // ====================================================================
        do_apply(PA_A, ID_A);
        do_pw_start();

        // 3-1 非法返回 (范围命中但 PTE 非法)
        do_pw_finish(1'b0, make_pte(PTE_HIT_BASE, PTE_HIT_UP, ERR_PAGE_FAULT, 11'h0aa, 23'h02000));
        chk("场景3: 非法返回后 hit = 0",         item.pw_finish_hit === 1'b0);
        chk("场景3: 非法返回后 pw_finish = 0",   item.pw_finish === 1'b0);

        // 3-2 合法返回, 但不命中该条目 (段高位不同)
        do_pw_finish(1'b0, make_pte(PTE_MISS_BASE, PTE_MISS_UP, '0, 11'h0bb, 23'h03000));
        chk("场景3: 合法不命中后 hit = 0",       item.pw_finish_hit === 1'b0);

        // 3-3 合法返回, 且命中该条目
        do_pw_finish(1'b0, make_pte(PTE_HIT_BASE, PTE_HIT_UP, '0, 11'h0aa, 23'h02000));
        chk("场景3: 合法命中后 hit = 1",         item.pw_finish_hit === 1'b1);
        chk("场景3: 命中写入对方的 pte 数据",    (item.pw_eid === 11'h0aa) && (item.pw_s_pfn === 23'h02000));
        chk("场景3: 在途时 pop_valid = 0",       pop_valid === 1'b0);

        // 3-4 再来的非法返回 / 合法不命中, 既不置 hit 也不改写已有数据
        do_pw_finish(1'b0, make_pte(PTE_HIT_BASE, PTE_HIT_UP, ERR_PAGE_FAULT, 11'h0cc, 23'h04000));
        chk("场景3: 非法返回不改写数据",         item.pw_s_pfn === 23'h02000);

        do_pw_finish(1'b0, make_pte(PTE_MISS_BASE, PTE_MISS_UP, '0, 11'h0bb, 23'h03000));
        chk("场景3: 再不命中后 hit 保持 1",      item.pw_finish_hit === 1'b1);
        chk("场景3: 再不命中不改写数据",         item.pw_s_pfn === 23'h02000);

        // 3-5 自己完成, 返回合法 PTE
        do_pw_finish(1'b1, make_pte(PTE_HIT_BASE, PTE_HIT_UP, '0, 11'h111, 23'h01000));
        chk("场景3: 自己完成 pw_finish = 1",     item.pw_finish === 1'b1);
        chk("场景3: 自己完成覆盖数据",           item.pw_s_pfn === 23'h01000);
        chk("场景3: 弹出条件满足",               pop_valid === 1'b1);

        do_pop();
        chk("场景3: 弹出后 valid = 0",           item.valid === 1'b0);

        // ====================================================================
        // 场景 4 (补充): 条目没发起 Page Walk, 被别人的合法 PTE 命中 -> 提前弹出
        // ====================================================================
        do_apply(PA_A, ID_A);
        chk("场景4: 申请后 pop_valid = 0",       pop_valid === 1'b0);
        chk("场景4: 申请后 pw_start_ready = 1", pw_start_ready === 1'b1);

        do_pw_finish(1'b0, make_pte(PTE_HIT_BASE, PTE_HIT_UP, '0, 11'h0aa, 23'h02000));
        chk("场景4: 被别人的合法 PTE 命中",      item.pw_finish_hit === 1'b1);
        chk("场景4: 未发起 PW 也能弹出",         pop_valid === 1'b1);
        chk("场景4: 条目仍是有效状态",           item.valid === 1'b1);
        chk("场景4: 命中后不再是发起候选",       pw_start_ready === 1'b0);

        do_pop();
        chk("场景4: 弹出后 valid = 0",           item.valid === 1'b0);

        // ====================================================================
        // 场景 5: 申请与刷新同拍 -> 新申请的条目直接带 flushed (申请在先, 刷新在后)
        // ====================================================================
        do_apply(PA_A, ID_A, 1'b1);
        chk("场景5: 申请后 valid = 1",           item.valid === 1'b1);
        chk("场景5: 申请后 flushed = 1",         item.flushed === 1'b1);
        chk("场景5: 申请后可直接弹出",           pop_valid === 1'b1);
        chk("场景5: 申请后不再发起 Page Walk",   pw_start_ready === 1'b0);

        do_pop();
        chk("场景5: 弹出后 valid = 0",           item.valid === 1'b0);

        // ====================================================================
        // 场景 6: 刷新按 32GB 段匹配, 忽略 flush_sel_pa 的 PA[34:30] (低 5 位)
        // ====================================================================
        do_apply(PA_A, ID_A);
        wait_cycle();
        flush_en     <= 1'b1;
        flush_sel    <= 1'b1;
        flush_sel_pa <= {PA_A[PA_WIDTH-1:PA_HIGH_LSB], 5'd0};
        wait_cycle();                   // 这一沿置 flushed
        flush_en     <= 1'b0;
        flush_sel    <= 1'b0;
        flush_sel_pa <= '0;
        chk("场景6: 同 32GB 段被刷新",            item.flushed === 1'b1);
        chk("场景6: 刷新后可弹出",                pop_valid === 1'b1);

        do_pop();
        chk("场景6: 弹出后 valid = 0",            item.valid === 1'b0);

        // ====================================================================
        // 场景 7: 申请当拍同时被当拍 PTE 命中 -> 新条目直接带 hit 和 PTE 数据
        // ====================================================================
        wait_cycle();
        apply_en             <= 1'b1;
        apply_flushed        <= 1'b0;
        apply_pw_finish_hit  <= 1'b1;
        apply_item.pa        <= PA_A;
        apply_item.id        <= ID_A;
        pw_finish_mark_en    <= 1'b1;
        pw_finish_mark_self  <= 1'b0;
        pw_finish_mark_item  <= make_pte(PTE_HIT_BASE, PTE_HIT_UP, '0, 11'h333, 23'h03000);
        wait_cycle();                   // 这一沿申请与标记同时生效
        apply_en             <= 1'b0;
        apply_pw_finish_hit  <= 1'b0;
        pw_finish_mark_en    <= 1'b0;
        pw_finish_mark_item  <= make_pte('0, '0, '0, '0, '0);
        chk("场景7: 申请后 valid = 1",            item.valid === 1'b1);
        chk("场景7: 申请当拍被 PTE 命中",         item.pw_finish_hit === 1'b1);
        chk("场景7: 写入 PTE 数据",               (item.pw_eid === 11'h333) && (item.pw_s_pfn === 23'h03000));
        chk("场景7: 新条目没有发起过 Page Walk",  (item.pw_start === 1'b0) && (item.pw_finish === 1'b0));
        chk("场景7: 命中后可直接弹出",            pop_valid === 1'b1);

        do_pop();
        chk("场景7: 弹出后 valid = 0",            item.valid === 1'b0);

        $display("\n%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "sdmq_item 单元自检失败: %0d 条", errors);
        end
        $finish;
    end

endmodule

`default_nettype wire
