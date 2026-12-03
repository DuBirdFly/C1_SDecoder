`default_nettype none

`timescale 1ns/1ps

// sdmq 单元自检 (不使用 UVM): 未命中申请 -> 年龄顺序 -> 弹出 / 发起 Page Walk /
// 置无效 / 将满 的基本流程.
//
// 场景 1: 两路同拍申请, 按年龄 (先写入的更老) 弹出
// 场景 2: 单笔申请 -> 发起 Page Walk -> 合法 PTE 返回 -> 弹出
// 场景 3: 同段两笔申请 -> 一次 Page Walk 的 PTE 同时命中两条 -> 依次弹出
// 场景 4: 非法的 Page Walk 结果 -> 不置 hit, 弹出时带回错误位
// 场景 5: 置无效 (inv_all) -> 条目 flushed -> 照常弹出
// 场景 6: almost_full 门限 (14 / 15 个已用条目) 与弹出后恢复
module tb_sdmq;

    import sdecoder_pkg::*;

    localparam int unsigned CLK_PERIOD_NS = 10;

    // 测试地址: {PA[47:35], PA[34:30], PA[29:0]}
    localparam logic [PA_WIDTH-1:0] PA_A = {13'h010, 5'd4, 30'h0};
    localparam logic [PA_WIDTH-1:0] PA_B = {13'h010, 5'd5, 30'h100};   // 与 PA_A 同段
    localparam logic [PA_WIDTH-1:0] PA_C = {13'h020, 5'd3, 30'h0};

    // 覆盖 PA_A / PA_B 的 PTE 范围: PA[47:35] 相同, PA[34:30] 覆盖 [3, 5]
    localparam logic [PA_BASE_WIDTH-1:0] PTE_AB_BASE = {13'h010, 5'd3};
    localparam logic [PA_UP_WIDTH-1:0]   PTE_AB_UP   = 5'd5;

    localparam logic [REQ_ID_WIDTH-1:0] ID_A = 8'h10;
    localparam logic [REQ_ID_WIDTH-1:0] ID_B = 8'h11;
    localparam logic [REQ_ID_WIDTH-1:0] ID_C = 8'h12;

    localparam logic [SDMQ_RSP_ERR_WIDTH-1:0] ERR_PAGE_FAULT = 5'b0_0001;

    logic                       clk;
    logic                       rst_n;

    logic                       cam0_miss_en;
    SDTLB_REQ_ITEM_t            cam0_miss_item;
    logic                       cam1_miss_en;
    SDTLB_REQ_ITEM_t            cam1_miss_item;

    logic                       almost_full;

    logic                       fill_valid;
    logic                       fill_ready;
    SDTLB_FILL_ITEM_t           fill_item;

    logic                       sdmq_pop_valid;
    logic                       sdmq_pop_ready;
    SDMQ_ITEM_t                 sdmq_pop_item;

    logic                       pwu_start_valid;
    logic                       pwu_start_ready;
    SDPWU_START_t               pwu_start_item;

    logic                       pwu_finish_valid;
    logic                       pwu_finish_ready;
    SDPWU_FINISH_t              pwu_finish_item;

    logic                       inv_en;
    logic                       inv_all;
    logic                       inv_sel;
    logic [PA_BASE_WIDTH-1:0]   inv_sel_pa;

    int unsigned checks = 0;
    int unsigned errors = 0;

    crg #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk   (clk  ),
        .rst_n (rst_n)
    );

    sdmq dut (
        .clk              (clk              ),
        .rst_n            (rst_n            ),

        .cam0_miss_en     (cam0_miss_en     ),
        .cam0_miss_item   (cam0_miss_item   ),
        .cam1_miss_en     (cam1_miss_en     ),
        .cam1_miss_item   (cam1_miss_item   ),

        .almost_full      (almost_full      ),

        .fill_valid       (fill_valid       ),
        .fill_ready       (fill_ready       ),
        .fill_item        (fill_item        ),

        .sdmq_pop_valid   (sdmq_pop_valid   ),
        .sdmq_pop_ready   (sdmq_pop_ready   ),
        .sdmq_pop_item    (sdmq_pop_item    ),

        .pwu_start_valid  (pwu_start_valid  ),
        .pwu_start_ready  (pwu_start_ready  ),
        .pwu_start_item   (pwu_start_item   ),

        .pwu_finish_valid (pwu_finish_valid ),
        .pwu_finish_ready (pwu_finish_ready ),
        .pwu_finish_item  (pwu_finish_item  ),

        .inv_en           (inv_en           ),
        .inv_all          (inv_all          ),
        .inv_sel          (inv_sel          ),
        .inv_sel_pa       (inv_sel_pa       )
    );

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

    // 造一个 SDPWU 返回的 PTE (token 字段固定, 其余由调用方给)
    function automatic SDPWU_FINISH_t make_pte(
        input logic [PA_BASE_WIDTH-1:0]      pa_base,
        input logic [PA_UP_WIDTH-1:0]        pa_up,
        input logic [SDMQ_RSP_ERR_WIDTH-1:0] err,
        input logic [EID_WIDTH-1:0]          eid,
        input logic [S_PFN_WIDTH-1:0]        s_pfn
    );
        SDPWU_FINISH_t pte;
        pte             = '0;
        pte.pa_base     = pa_base;
        pte.pa_up       = pa_up;
        pte.err         = err;
        pte.eid         = eid;
        pte.s_pfn       = s_pfn;
        pte.token_id    = 11'h222;
        pte.token_value = 10'h0aa;
        return pte;
    endfunction

    // 按 req_id 找条目号 (找不到返回 -1)
    function automatic int find_item(input logic [REQ_ID_WIDTH-1:0] id);
        find_item = -1;
        for (int i = 0; i < SDMQ_DEPTH; i++) begin
            if (dut.item[i].valid === 1'b1 && dut.item[i].req_id === id) begin
                find_item = i;
            end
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
        pwu_start_valid = 1'b1;         // 阻塞赋值, 当拍即可组合出 pwu_start_item
        wait (pwu_start_ready === 1'b1);
        #1;                             // 等组合逻辑 (delta 稳定) 后再取边带
        got = pwu_start_item;
        wait_cycle();                   // 这一沿握手, 条目 pw_start 置 1
        pwu_start_valid = 1'b0;
        wait_cycle();
    endtask

    // Page Walk 返回: 拉高一拍
    task automatic do_pw_finish(input SDPWU_FINISH_t pte);
        wait_cycle();
        pwu_finish_item  <= pte;
        pwu_finish_valid <= 1'b1;
        wait_cycle();                   // 这一沿握手
        pwu_finish_valid <= 1'b0;
        pwu_finish_item  <= '0;
    endtask

    // 按段置无效 (拉高一拍), pa_base 是 PA[47:30]
    task automatic do_inv_sel(input logic [PA_BASE_WIDTH-1:0] pa_base);
        wait_cycle();
        inv_en     <= 1'b1;
        inv_sel    <= 1'b1;
        inv_sel_pa <= pa_base;
        wait_cycle();                   // 这一沿置 flushed
        inv_en     <= 1'b0;
        inv_sel    <= 1'b0;
        inv_sel_pa <= '0;
    endtask

    // 置无效全部条目 (拉高一拍)
    task automatic do_inv_all();
        wait_cycle();
        inv_en  <= 1'b1;
        inv_all <= 1'b1;
        wait_cycle();                   // 这一沿置 flushed
        inv_en  <= 1'b0;
        inv_all <= 1'b0;
    endtask

    SDMQ_ITEM_t     got;
    SDPWU_START_t   start;
    SDPWU_FINISH_t  pte;
    int             idx_a;
    int             idx_b;
    int             idx;
    logic [REQ_ID_WIDTH-1:0] loop_id;

    initial begin
        cam0_miss_en      = 1'b0;
        cam0_miss_item    = '0;
        cam1_miss_en      = 1'b0;
        cam1_miss_item    = '0;
        sdmq_pop_ready    = 1'b0;
        pwu_start_valid   = 1'b0;
        pwu_finish_valid  = 1'b0;
        pwu_finish_item   = '0;
        inv_en            = 1'b0;
        inv_all           = 1'b0;
        inv_sel           = 1'b0;
        inv_sel_pa        = '0;

        wait (rst_n === 1'b1);
        repeat (5) wait_cycle();

        do_reset_check();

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
        do_inv_all();
        chk("场景1: flushed 后可弹出",            sdmq_pop_valid === 1'b1);

        do_pop(got);
        chk("场景1: 先弹出更老的 cam0 申请",      got.req_id === ID_A);
        chk("场景1: 弹出后该条目 valid = 0",      dut.item[idx_a].valid === 1'b0);

        do_pop(got);
        chk("场景1: 再弹出 cam1 申请",            got.req_id === ID_B);

        // ====================================================================
        // 场景 2: 单笔申请 -> 发起 Page Walk -> 合法 PTE -> 弹出
        // ====================================================================
        do_miss0(PA_A, ID_A);
        idx = find_item(ID_A);

        do_pw_start(start);
        chk("场景2: 启动请求的 pa 正确",          start.pa === PA_A);
        chk("场景2: start 向量 one-hot",          $onehot(start.sdmq_start_vector));
        chk("场景2: start 向量指向该条目",        start.sdmq_start_vector[idx] === 1'b1);
        chk("场景2: 条目 pw_start 置 1",          dut.item[idx].pw_start === 1'b1);
        chk("场景2: 在途时不能弹出",              sdmq_pop_valid === 1'b0);

        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, '0, 11'h111, 23'h01000);
        pte.sdmq_start_vector = start.sdmq_start_vector;
        do_pw_finish(pte);
        chk("场景2: pw_finish 置 1",              dut.item[idx].pw_finish === 1'b1);
        chk("场景2: pw_finish_hit 置 1",          dut.item[idx].pw_finish_hit === 1'b1);
        chk("场景2: 写入 PTE 数据",               dut.item[idx].pw_s_pfn === 23'h01000);
        chk("场景2: 完成后可弹出",                sdmq_pop_valid === 1'b1);

        do_pop(got);
        chk("场景2: 弹出的 id 正确",              got.req_id === ID_A);
        chk("场景2: 弹出的条目带命中标记",        got.pw_finish_hit === 1'b1);
        chk("场景2: 弹出的条目带 PTE 数据",       got.pw_s_pfn === 23'h01000);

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
        chk("场景3: 两条都被 PTE 命中",           (dut.item[idx_a].pw_finish_hit === 1'b1) &&
                                                  (dut.item[idx_b].pw_finish_hit === 1'b1));
        chk("场景3: 后面的条目也写入 PTE 数据",   dut.item[idx_b].pw_s_pfn === 23'h02000);

        do_pop(got);
        chk("场景3: 先弹出更老的",                got.req_id === ID_A);
        do_pop(got);
        chk("场景3: 再弹出年轻的",                got.req_id === ID_B);

        // ====================================================================
        // 场景 4: 非法的 Page Walk 结果 -> 不置 hit, 弹出带回错误位
        // ====================================================================
        do_miss0(PA_C, ID_C);
        idx = find_item(ID_C);

        do_pw_start(start);
        pte = make_pte(PTE_AB_BASE, PTE_AB_UP, ERR_PAGE_FAULT, 11'h333, 23'h03000);
        pte.sdmq_start_vector = start.sdmq_start_vector;
        do_pw_finish(pte);
        chk("场景4: 非法 PTE 不置 pw_finish_hit", dut.item[idx].pw_finish_hit === 1'b0);
        chk("场景4: 非法 PTE 仍置 pw_finish",     dut.item[idx].pw_finish === 1'b1);
        chk("场景4: 条目带回错误位",              dut.item[idx].pw_err !== '0);

        do_pop(got);
        chk("场景4: 弹出的条目带错误位",          got.pw_err !== '0);
        chk("场景4: 弹出的条目没有命中",          got.pw_finish_hit === 1'b0);

        // ====================================================================
        // 场景 5: 按段置无效 (inv_sel) 只刷命中的段, inv_all 刷全部
        // ====================================================================
        do_miss_both(PA_A, ID_A, PA_C, ID_C);
        idx_a = find_item(ID_A);
        idx   = find_item(ID_C);

        do_inv_sel(PA_A[PA_WIDTH-1:PA_BASE_LSB]);
        chk("场景5: 命中段的条目被标记 flushed",  dut.item[idx_a].flushed === 1'b1);
        chk("场景5: 不同段的条目不受影响",        dut.item[idx].flushed === 1'b0);
        chk("场景5: 只有 flushed 的条目可弹出",   sdmq_pop_valid === 1'b1);

        do_pop(got);
        chk("场景5: 弹出的是被刷的条目",          got.req_id === ID_A);
        chk("场景5: 弹出的条目带 flushed",        got.flushed === 1'b1);

        do_inv_all();
        do_pop(got);
        chk("场景5: inv_all 后另一条也可弹出",    got.req_id === ID_C);

        // ====================================================================
        // 场景 6: almost_full 门限
        // ====================================================================
        for (int i = 0; i < 14; i++) begin
            loop_id = 8'h40 + i[REQ_ID_WIDTH-1:0];
            do_miss0(PA_A, loop_id);
        end
        chk("场景6: 14 个已用时 almost_full = 0", almost_full === 1'b0);

        do_miss0(PA_A, 8'h4e);
        chk("场景6: 15 个已用时 almost_full = 1", almost_full === 1'b1);

        do_inv_all();
        do_pop(got);
        chk("场景6: 弹出 1 个后 almost_full = 0", almost_full === 1'b0);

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
        chk("复位后 pwu_start_ready = 0",  pwu_start_ready === 1'b0);
        chk("复位后 fill_valid = 0",       fill_valid === 1'b0);
    endtask

endmodule

`default_nettype wire
