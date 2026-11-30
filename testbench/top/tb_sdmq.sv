`default_nettype none

`timescale 1ns/1ps

// sdmq 的单元自检 (不使用 UVM)
//
// 覆盖:
//   1. cam0 / cam1 同拍未命中 -> 两个条目, cam1 取高位空闲条目, 年龄顺序 cam0 在前;
//   2. Page Walk 请求的 valid / item 在 ready 为 0 期间保持稳定;
//   3. 合法段式 PTE: 一次 Page Walk 命中多个 SDMQ 条目, 发起条目回填 SDTLB,
//      其它被 PTE 覆盖的条目只标 pte_hit (不重复回填);
//   4. 弹出 valid / item 在 ready 为 0 期间保持稳定; 弹出顺序按年龄;
//   5. 非法 PTE: 不回填, page_walk_err 记到发起条目, 弹出时带回;
//   6. 置无效: 按 PA[47:30] 命中, flushed 条目不再发起 Page Walk, 且阻止回填;
//   7. fill_ready = 0 时回填被丢弃;
//   8. 15 个条目的将满门限, inv_all 后按年龄顺序排空.
module tb_sdmq;

    import sdecoder_pkg::*;

    localparam int unsigned CLK_PERIOD_NS = 10;
    localparam int unsigned TIMEOUT       = 40;

    // 测试地址: {PA[47:35], PA[34:30], PA[29:0]}
    localparam logic [PA_WIDTH-1:0] PA_A = {13'h010, 5'd4, 30'h0};
    localparam logic [PA_WIDTH-1:0] PA_B = {13'h010, 5'd5, 30'h0};
    localparam logic [PA_WIDTH-1:0] PA_C = {13'h020, 5'd3, 30'h0};
    localparam logic [PA_WIDTH-1:0] PA_D = {13'h030, 5'd1, 30'h0};
    localparam logic [PA_WIDTH-1:0] PA_E = {13'h040, 5'd2, 30'h0};
    localparam logic [PA_WIDTH-1:0] PA_F = {13'h041, 5'd7, 30'h0};
    localparam logic [PA_WIDTH-1:0] PA_G = {13'h060, 5'd4, 30'h0};
    localparam logic [PA_WIDTH-1:0] PA_H = {13'h060, 5'd5, 30'h0};

    localparam logic [REQ_ID_WIDTH-1:0] ID_A = 8'h10;
    localparam logic [REQ_ID_WIDTH-1:0] ID_B = 8'h11;
    localparam logic [REQ_ID_WIDTH-1:0] ID_C = 8'h12;
    localparam logic [REQ_ID_WIDTH-1:0] ID_D = 8'h13;
    localparam logic [REQ_ID_WIDTH-1:0] ID_E = 8'h14;
    localparam logic [REQ_ID_WIDTH-1:0] ID_F = 8'h15;
    localparam logic [REQ_ID_WIDTH-1:0] ID_G = 8'h16;
    localparam logic [REQ_ID_WIDTH-1:0] ID_H = 8'h17;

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

    logic                       sdmq_pw_valid;
    logic                       sdmq_pw_ready;
    SDPWU_START_t               sdmq_pw_item;

    logic                       pwu_finish_valid;
    logic                       pwu_finish_ready;
    SDPWU_FINISH_t              pwu_finish_item;

    logic                       inv_en;
    logic                       inv_all;
    logic                       inv_sel;
    logic [PA_BASE_WIDTH-1:0]   inv_sel_pa;

    int unsigned                checks = 0;
    int unsigned                errors = 0;

    crg #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk   (clk  ),
        .rst_n (rst_n)
    );

    sdmq dut (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .cam0_miss_en       (cam0_miss_en       ),
        .cam0_miss_item     (cam0_miss_item     ),
        .cam1_miss_en       (cam1_miss_en       ),
        .cam1_miss_item     (cam1_miss_item     ),

        .almost_full        (almost_full        ),

        .fill_valid         (fill_valid         ),
        .fill_ready         (fill_ready         ),
        .fill_item          (fill_item          ),

        .sdmq_pop_valid     (sdmq_pop_valid     ),
        .sdmq_pop_ready     (sdmq_pop_ready     ),
        .sdmq_pop_item      (sdmq_pop_item      ),

        .sdmq_pw_valid      (sdmq_pw_valid      ),
        .sdmq_pw_ready      (sdmq_pw_ready      ),
        .sdmq_pw_item       (sdmq_pw_item       ),

        .pwu_finish_valid   (pwu_finish_valid   ),
        .pwu_finish_ready   (pwu_finish_ready   ),
        .pwu_finish_item    (pwu_finish_item    ),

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
        $fsdbDumpvars(0, tb_sdmq, "+all");
        $display("===============================================");
    end
`endif

    // 本 tb 不需要行内检查, 只做简单的计数
    task automatic chk(input string name, input logic cond);
        checks++;
        if (cond !== 1'b1) begin
            errors++;
            $display("[ERROR] @%0t: %s", $realtime, name);
        end
    endtask

    task automatic tick();
        @(posedge clk);
        @(negedge clk);
    endtask

    task automatic wait_pw_valid();
        int n;
        n = 0;
        while ((sdmq_pw_valid !== 1'b1) && (n < TIMEOUT)) begin
            tick();
            n++;
        end
        chk("等待 sdmq_pw_valid 超时", sdmq_pw_valid === 1'b1);
    endtask

    task automatic wait_pop_valid();
        int n;
        n = 0;
        while ((sdmq_pop_valid !== 1'b1) && (n < TIMEOUT)) begin
            tick();
            n++;
        end
        chk("等待 sdmq_pop_valid 超时", sdmq_pop_valid === 1'b1);
    endtask

    // 在 ready 为 0 期间检查 pw 输出保持
    task automatic hold_pw(input int cycles);
        SDPWU_START_t item0;
        item0 = sdmq_pw_item;
        repeat (cycles) begin
            tick();
            chk("pw_valid 在等待期间保持", sdmq_pw_valid === 1'b1);
            chk("pw_item 在等待期间保持", sdmq_pw_item === item0);
        end
    endtask

    task automatic hold_pop(input int cycles);
        SDMQ_ITEM_t item0;
        item0 = sdmq_pop_item;
        repeat (cycles) begin
            tick();
            chk("pop_valid 在等待期间保持", sdmq_pop_valid === 1'b1);
            chk("pop_item 在等待期间保持", sdmq_pop_item === item0);
        end
    endtask

    task automatic pw_handshake();
        @(posedge clk);
        sdmq_pw_ready <= 1'b1;
        @(negedge clk);
        chk("pw 握手当拍 valid", sdmq_pw_valid === 1'b1);
        @(posedge clk);
        sdmq_pw_ready <= 1'b0;
        @(negedge clk);
    endtask

    task automatic pop_handshake();
        @(posedge clk);
        sdmq_pop_ready <= 1'b1;
        @(negedge clk);
        chk("pop 握手当拍 valid", sdmq_pop_valid === 1'b1);
        @(posedge clk);
        sdmq_pop_ready <= 1'b0;
        @(negedge clk);
    endtask

    task automatic miss_pulse(
        input bit                       c0_en,
        input logic [PA_WIDTH-1:0]      c0_pa,
        input logic [REQ_ID_WIDTH-1:0]  c0_id,
        input bit                       c1_en,
        input logic [PA_WIDTH-1:0]      c1_pa,
        input logic [REQ_ID_WIDTH-1:0]  c1_id
    );
        @(posedge clk);
        cam0_miss_en   <= c0_en;
        cam0_miss_item <= '{id: c0_id, pa: c0_pa};
        cam1_miss_en   <= c1_en;
        cam1_miss_item <= '{id: c1_id, pa: c1_pa};
        @(negedge clk);
        @(posedge clk);
        cam0_miss_en   <= 1'b0;
        cam0_miss_item <= '0;
        cam1_miss_en   <= 1'b0;
        cam1_miss_item <= '0;
        @(negedge clk);
    endtask

    // 装填一笔后, 下一拍用 inv_all 把它标成 flushed, 避免它被 Page Walk 选择器抓走
    task automatic miss_and_flush_all(
        input logic [PA_WIDTH-1:0]      pa,
        input logic [REQ_ID_WIDTH-1:0]  id
    );
        @(posedge clk);
        cam0_miss_en   <= 1'b1;
        cam0_miss_item <= '{id: id, pa: pa};
        @(negedge clk);
        @(posedge clk);
        cam0_miss_en   <= 1'b0;
        cam0_miss_item <= '0;
        inv_en         <= 1'b1;
        inv_all        <= 1'b1;
        inv_sel        <= 1'b0;
        inv_sel_pa     <= '0;
        @(negedge clk);
        @(posedge clk);
        inv_en   <= 1'b0;
        inv_all  <= 1'b0;
        @(negedge clk);
    endtask

    task automatic inv_pulse(
        input bit                       all,
        input bit                       sel,
        input logic [PA_BASE_WIDTH-1:0] pa
    );
        @(posedge clk);
        inv_en     <= 1'b1;
        inv_all    <= all;
        inv_sel    <= sel;
        inv_sel_pa <= pa;
        @(negedge clk);
        @(posedge clk);
        inv_en     <= 1'b0;
        inv_all    <= 1'b0;
        inv_sel    <= 1'b0;
        inv_sel_pa <= '0;
        @(negedge clk);
    endtask

    // 在 finish 当拍驱动 pwu_finish_*, 并在同一拍检查 fill_valid / fill_item
    task automatic finish_pulse(
        input SDPWU_FINISH_t        fin,
        input bit                   fill_ready_val,
        input bit                   exp_fill,
        input SDTLB_FILL_ITEM_t     exp_fill_item
    );
        @(posedge clk);
        pwu_finish_valid <= 1'b1;
        pwu_finish_item  <= fin;
        fill_ready       <= fill_ready_val;
        @(negedge clk);
        chk("pwu_finish_ready 恒为 1", pwu_finish_ready === 1'b1);
        chk("finish 当拍 fill_valid", fill_valid === exp_fill);
        if (exp_fill) begin
            chk("finish 当拍 fill_item", fill_item === exp_fill_item);
        end
        @(posedge clk);
        pwu_finish_valid <= 1'b0;
        pwu_finish_item  <= '0;
        fill_ready       <= 1'b1;
        @(negedge clk);
    endtask

    function automatic SDPWU_FINISH_t mk_finish(
        input logic [SDMQ_IDX_WIDTH-1:0]    idx,
        input logic                         hit,
        input logic [PA_BASE_WIDTH-1:0]     pa_base,
        input logic [PA_UP_WIDTH-1:0]       pa_up,
        input logic [EID_WIDTH-1:0]         eid,
        input logic [TOKEN_ID_WIDTH-1:0]    token_id,
        input logic [TOKEN_VALUE_WIDTH-1:0] token_value,
        input logic [S_PFN_WIDTH-1:0]       s_pfn,
        input logic [SDMQ_RSP_ERR_WIDTH-1:0] err
    );
        SDPWU_FINISH_t f;
        f            = '0;
        f.sdmq_idx   = idx;
        f.hit        = hit;
        f.pa_base    = pa_base;
        f.pa_up      = pa_up;
        f.eid        = eid;
        f.token_id   = token_id;
        f.token_value = token_value;
        f.s_pfn      = s_pfn;
        f.err        = err;
        return f;
    endfunction

    function automatic SDTLB_FILL_ITEM_t mk_fill(
        input logic [PA_BASE_WIDTH-1:0]     pa_base,
        input logic [PA_UP_WIDTH-1:0]       pa_up,
        input logic [EID_WIDTH-1:0]         eid,
        input logic [TOKEN_ID_WIDTH-1:0]    token_id,
        input logic [TOKEN_VALUE_WIDTH-1:0] token_value,
        input logic [S_PFN_WIDTH-1:0]       s_pfn
    );
        SDTLB_FILL_ITEM_t f;
        f.tag_item.pa_base     = pa_base;
        f.tag_item.pa_up       = pa_up;
        f.data_item.eid        = eid;
        f.data_item.token_id   = token_id;
        f.data_item.token_value = token_value;
        f.data_item.s_pfn      = s_pfn;
        return f;
    endfunction

    task automatic check_pop_item(
        input logic [REQ_ID_WIDTH-1:0]      exp_id,
        input logic [PA_WIDTH-1:0]          exp_pa,
        input bit                           exp_pte_hit,
        input bit                           exp_flushed,
        input bit                           exp_finish,
        input logic [SDMQ_RSP_ERR_WIDTH-1:0] exp_err
    );
        chk("pop_item.valid", sdmq_pop_item.valid === 1'b1);
        chk("pop_item.req_id", sdmq_pop_item.req_id === exp_id);
        chk("pop_item.req_pa", sdmq_pop_item.req_pa === exp_pa[PA_MEM_WIDTH-1:0]);
        chk("pop_item.pte_hit", sdmq_pop_item.pte_hit === exp_pte_hit);
        chk("pop_item.flushed", sdmq_pop_item.flushed === exp_flushed);
        chk("pop_item.page_walk_finish", sdmq_pop_item.page_walk_finish === exp_finish);
        chk("pop_item.page_walk_err", sdmq_pop_item.page_walk_err === exp_err);
    endtask

    initial begin
        // 复位期间输入全 0; fill_ready 常态给 1, pop / pw 先不握手
        cam0_miss_en     = 1'b0;
        cam0_miss_item   = '0;
        cam1_miss_en     = 1'b0;
        cam1_miss_item   = '0;
        fill_ready       = 1'b1;
        sdmq_pop_ready   = 1'b0;
        sdmq_pw_ready    = 1'b0;
        pwu_finish_valid = 1'b0;
        pwu_finish_item  = '0;
        inv_en           = 1'b0;
        inv_all          = 1'b0;
        inv_sel          = 1'b0;
        inv_sel_pa       = '0;

        wait (rst_n === 1'b1);
        repeat (3) @(posedge clk);

        // ==================================================================
        // 1) 同拍两笔未命中 + 年龄 / 输出保持
        // ==================================================================
        $display("");
        $display("--------------------------------------------------------------");
        $display("1) cam0 / cam1 同拍装填, 年龄顺序与 pw 输出保持");

        miss_pulse(1'b1, PA_A, ID_A, 1'b1, PA_B, ID_B);

        // cam0 取最低空闲条目 0, cam1 取最高空闲条目 15
        chk("cam0 装进 entry 0", (dut.valid_vec[0] === 1'b1));
        chk("cam1 装进 entry 15", (dut.valid_vec[15] === 1'b1));
        chk("entry 0 PA", (dut.item[0].req_pa === PA_A[PA_MEM_WIDTH-1:0]));
        chk("entry 15 PA", (dut.item[15].req_pa === PA_B[PA_MEM_WIDTH-1:0]));
        chk("entry 0 id", (dut.item[0].req_id === ID_A));
        chk("entry 15 id", (dut.item[15].req_id === ID_B));
        chk("两笔装填后 almost_full 仍为 0", (almost_full === 1'b0));

        // 最老的是 entry 0
        wait_pw_valid();
        chk("第一个 PW 是 entry 0", (sdmq_pw_item.sdmq_idx === SDMQ_IDX_WIDTH'(0)));
        chk("第一个 PW PA 正确", (sdmq_pw_item.pa === PA_A));
        hold_pw(2);
        pw_handshake();
        chk("entry 0 page_walk_start", (dut.item[0].page_walk_start === 1'b1));

        // 第二个是 entry 15 (cam1 同拍那笔更年轻)
        wait_pw_valid();
        chk("第二个 PW 是 entry 15", (sdmq_pw_item.sdmq_idx === SDMQ_IDX_WIDTH'(15)));
        chk("第二个 PW PA 正确", (sdmq_pw_item.pa === PA_B));
        pw_handshake();
        chk("entry 15 page_walk_start", (dut.item[15].page_walk_start === 1'b1));

        repeat (2) tick();
        chk("两个 PW 都在途后没有新的 pw_valid", (sdmq_pw_valid === 1'b0));

        // 合法段式 PTE: 覆盖 entry 0 (up=4) 和 entry 15 (up=5)
        begin
            SDPWU_FINISH_t      fin0;
            SDTLB_FILL_ITEM_t   exp_fill0;

            fin0 = mk_finish(4'd0, 1'b1, {13'h010, 5'd3}, 5'd5,
                             11'h111, 11'h222, 10'h0aa, 23'h01000, '0);
            exp_fill0 = mk_fill({13'h010, 5'd3}, 5'd5,
                                11'h111, 11'h222, 10'h0aa, 23'h01000);
            finish_pulse(fin0, 1'b1, 1'b1, exp_fill0);

            chk("entry 0 page_walk_finish", (dut.item[0].page_walk_finish === 1'b1));
            chk("entry 0 pte_hit", (dut.item[0].pte_hit === 1'b1));
            chk("entry 0 pte_hit_pa_base", (dut.item[0].pte_hit_pa_base === {13'h010, 5'd3}));
            chk("entry 0 pte_hit_s_pfn (原始 S_PFN)", (dut.item[0].pte_hit_s_pfn === 23'h01000));
            chk("entry 0 pte_hit_eid", (dut.item[0].pte_hit_eid === 11'h111));
            chk("entry 0 pte_hit_token_id", (dut.item[0].pte_hit_token_id === 11'h222));
            chk("entry 0 pte_hit_token_value", (dut.item[0].pte_hit_token_value === 10'h0aa));
            chk("entry 0 page_walk_err 为 0", (dut.item[0].page_walk_err === '0));

            // entry 15 也被同一个 PTE 命中, 但它自己的 Page Walk 还没结束
            chk("entry 15 被 PTE 命中", (dut.item[15].pte_hit === 1'b1));
            chk("entry 15 pte_hit_pa_base", (dut.item[15].pte_hit_pa_base === {13'h010, 5'd3}));
            chk("entry 15 pte_hit_s_pfn", (dut.item[15].pte_hit_s_pfn === 23'h01000));
            chk("entry 15 page_walk_finish 还没置起", (dut.item[15].page_walk_finish === 1'b0));
            chk("entry 15 仍 page_walk_busy", (dut.page_walk_busy_vec[15] === 1'b1));
        end

        // 弹出 entry 0: 正常 pte_hit 响应
        wait_pop_valid();
        check_pop_item(ID_A, PA_A, 1'b1, 1'b0, 1'b1, '0);
        chk("pop entry 0 pte_hit_pa_base", (sdmq_pop_item.pte_hit_pa_base === {13'h010, 5'd3}));
        chk("pop entry 0 pte_hit_s_pfn", (sdmq_pop_item.pte_hit_s_pfn === 23'h01000));
        hold_pop(2);
        pop_handshake();
        chk("entry 0 弹出后 valid 清 0", (dut.valid_vec[0] === 1'b0));

        repeat (2) tick();
        chk("只有 entry 15 在途时没有 pop_valid", (sdmq_pop_valid === 1'b0));

        // entry 15 自己完成 Page Walk: pte_hit 已经为 1, 这次不应重复回填,
        // 而且 pte_hit_* 必须保留"先写入"的那一份
        begin
            SDPWU_FINISH_t fin15;
            fin15 = mk_finish(4'd15, 1'b1, {13'h010, 5'd3}, 5'd5,
                              11'h5a5, 11'h3c3, 10'h155, 23'h02000, '0);
            finish_pulse(fin15, 1'b1, 1'b0, '0);
            chk("entry 15 page_walk_finish", (dut.item[15].page_walk_finish === 1'b1));
            chk("entry 15 pte_hit 保持", (dut.item[15].pte_hit === 1'b1));
            chk("entry 15 保留先写入的 pte_hit_s_pfn", (dut.item[15].pte_hit_s_pfn === 23'h01000));
            chk("entry 15 保留先写入的 pte_hit_eid", (dut.item[15].pte_hit_eid === 11'h111));
        end

        wait_pop_valid();
        check_pop_item(ID_B, PA_B, 1'b1, 1'b0, 1'b1, '0);
        chk("pop entry 15 pte_hit_s_pfn 是先写入的值", (sdmq_pop_item.pte_hit_s_pfn === 23'h01000));
        chk("pop entry 15 pte_hit_eid 是先写入的值", (sdmq_pop_item.pte_hit_eid === 11'h111));
        pop_handshake();
        chk("entry 15 弹出后 valid 清 0", (dut.valid_vec[15] === 1'b0));
        chk("队列排空后 almost_full 为 0", (almost_full === 1'b0));
        chk("队列排空后计数为 0", (dut.occupy_cnt === '0));

        // ==================================================================
        // 2) 非法 PTE + 置无效 (选中) 阻止回填
        // ==================================================================
        $display("");
        $display("--------------------------------------------------------------");
        $display("2) 非法 PTE / 置无效阻止回填");

        miss_pulse(1'b1, PA_C, ID_C, 1'b0, '0, '0);
        miss_pulse(1'b1, PA_D, ID_D, 1'b0, '0, '0);
        chk("PA_C 装进 entry 0", (dut.item[0].req_pa === PA_C[PA_MEM_WIDTH-1:0]));
        chk("PA_D 装进 entry 1", (dut.item[1].req_pa === PA_D[PA_MEM_WIDTH-1:0]));

        wait_pw_valid();
        chk("PA_C 的 PW 是 entry 0", (sdmq_pw_item.sdmq_idx === SDMQ_IDX_WIDTH'(0)));
        pw_handshake();
        wait_pw_valid();
        chk("PA_D 的 PW 是 entry 1", (sdmq_pw_item.sdmq_idx === SDMQ_IDX_WIDTH'(1)));
        pw_handshake();

        // 非法 PTE: 缺页
        begin
            SDPWU_FINISH_t fin_err;
            fin_err = mk_finish(4'd0, 1'b0, '0, '0, '0, '0, '0, '0,
                                (SDMQ_RSP_ERR_WIDTH'(1) << SDMQ_RSP_ERR_PAGE_FAULT_BIT));
            finish_pulse(fin_err, 1'b1, 1'b0, '0);

            chk("非法 finish 后 entry 0 page_walk_finish", (dut.item[0].page_walk_finish === 1'b1));
            chk("非法 finish 后 entry 0 不 pte_hit", (dut.item[0].pte_hit === 1'b0));
            chk("非法 finish 后 entry 0 page_walk_err",
                (dut.item[0].page_walk_err[SDMQ_RSP_ERR_PAGE_FAULT_BIT] === 1'b1));
        end

        wait_pop_valid();
        check_pop_item(ID_C, PA_C, 1'b0, 1'b0, 1'b1,
                       (SDMQ_RSP_ERR_WIDTH'(1) << SDMQ_RSP_ERR_PAGE_FAULT_BIT));
        pop_handshake();

        // 置无效选中 PA_D: entry 1 在途, 先标 flushed, 不能弹出
        inv_pulse(1'b0, 1'b1, PA_D[PA_WIDTH-1:PA_BASE_LSB]);
        chk("entry 1 flushed", (dut.item[1].flushed === 1'b1));
        chk("entry 1 仍在途", (dut.page_walk_busy_vec[1] === 1'b1));
        repeat (2) tick();
        chk("在途的 flushed 条目不能弹出", (sdmq_pop_valid === 1'b0));

        // 合法 PTE 完成 entry 1: 因为 flushed 已经为 1, 不装填
        begin
            SDPWU_FINISH_t fin_pg;
            fin_pg = mk_finish(4'd1, 1'b1, PA_D[PA_WIDTH-1:PA_BASE_LSB],
                               PA_D[PA_BASE_LSB +: PA_UP_WIDTH],
                               11'h333, 11'h444, 10'h0bb, 23'h02000, '0);
            finish_pulse(fin_pg, 1'b1, 1'b0, '0);

            chk("flushed 条目 finish 后 pte_hit", (dut.item[1].pte_hit === 1'b1));
            chk("flushed 条目 finish 后 page_walk_finish", (dut.item[1].page_walk_finish === 1'b1));
            chk("flushed 条目 finish 后 flushed 保持", (dut.item[1].flushed === 1'b1));
        end

        wait_pop_valid();
        check_pop_item(ID_D, PA_D, 1'b1, 1'b1, 1'b1, '0);
        pop_handshake();
        chk("entry 1 弹出后 valid 清 0", (dut.valid_vec[1] === 1'b0));

        // ==================================================================
        // 3) fill_ready = 0 时丢弃回填; fill_ready = 1 时页式回填
        // ==================================================================
        $display("");
        $display("--------------------------------------------------------------");
        $display("3) fill_ready 决定回填是否发生");

        miss_pulse(1'b1, PA_E, ID_E, 1'b0, '0, '0);
        chk("PA_E 装进 entry 0", (dut.item[0].req_pa === PA_E[PA_MEM_WIDTH-1:0]));
        wait_pw_valid();
        pw_handshake();

        begin
            SDPWU_FINISH_t fin_e;
            fin_e = mk_finish(4'd0, 1'b1, PA_E[PA_WIDTH-1:PA_BASE_LSB],
                              PA_E[PA_BASE_LSB +: PA_UP_WIDTH],
                              11'h555, 11'h666, 10'h0cc, 23'h03000, '0);
            finish_pulse(fin_e, 1'b0, 1'b0, '0);
            chk("fill_ready=0 时不回填 entry 0", (dut.item[0].pte_hit === 1'b1));
        end

        wait_pop_valid();
        check_pop_item(ID_E, PA_E, 1'b1, 1'b0, 1'b1, '0);
        pop_handshake();

        miss_pulse(1'b1, PA_F, ID_F, 1'b0, '0, '0);
        chk("PA_F 装进 entry 0", (dut.item[0].req_pa === PA_F[PA_MEM_WIDTH-1:0]));
        wait_pw_valid();
        pw_handshake();

        begin
            SDPWU_FINISH_t      fin_f;
            SDTLB_FILL_ITEM_t   exp_fill_f;
            fin_f = mk_finish(4'd0, 1'b1, PA_F[PA_WIDTH-1:PA_BASE_LSB],
                              PA_F[PA_BASE_LSB +: PA_UP_WIDTH],
                              11'h777, 11'h488, 10'h0dd, 23'h04000, '0);
            exp_fill_f = mk_fill(PA_F[PA_WIDTH-1:PA_BASE_LSB],
                                 PA_F[PA_BASE_LSB +: PA_UP_WIDTH],
                                 11'h777, 11'h488, 10'h0dd, 23'h04000);
            finish_pulse(fin_f, 1'b1, 1'b1, exp_fill_f);
            chk("页式回填后 entry 0 pte_hit_pa_base",
                (dut.item[0].pte_hit_pa_base === PA_F[PA_WIDTH-1:PA_BASE_LSB]));
            chk("页式回填后 entry 0 pte_hit_s_pfn",
                (dut.item[0].pte_hit_s_pfn === 23'h04000));
        end

        wait_pop_valid();
        check_pop_item(ID_F, PA_F, 1'b1, 1'b0, 1'b1, '0);
        pop_handshake();
        chk("第三段结束后计数为 0", (dut.occupy_cnt === '0));

        // ==================================================================
        // 3.5) 弹出寄存器持有期间, 条目被后面的 PTE 命中, 输出要跟着更新
        // ==================================================================
        $display("");
        $display("--------------------------------------------------------------");
        $display("3.5) 弹出寄存器持有期间被 PTE 命中");

        miss_pulse(1'b1, PA_G, ID_G, 1'b0, '0, '0);
        miss_pulse(1'b1, PA_H, ID_H, 1'b0, '0, '0);
        wait_pw_valid();
        chk("PA_G 的 PW 是 entry 0", (sdmq_pw_item.sdmq_idx === SDMQ_IDX_WIDTH'(0)));
        pw_handshake();
        wait_pw_valid();
        chk("PA_H 的 PW 是 entry 1", (sdmq_pw_item.sdmq_idx === SDMQ_IDX_WIDTH'(1)));
        pw_handshake();

        // entry 0 先以缺页结束, 弹出寄存器把它抓住, 但先不握手
        begin
            SDPWU_FINISH_t fin_err_g;
            fin_err_g = mk_finish(4'd0, 1'b0, '0, '0, '0, '0, '0, '0,
                                  (SDMQ_RSP_ERR_WIDTH'(1) << SDMQ_RSP_ERR_PAGE_FAULT_BIT));
            finish_pulse(fin_err_g, 1'b1, 1'b0, '0);
        end

        wait_pop_valid();
        chk("持有的是 entry 0, 目前是缺页响应", (sdmq_pop_item.req_id === ID_G));
        chk("持有期间 pte_hit 还是 0", (sdmq_pop_item.pte_hit === 1'b0));
        hold_pop(1);

        // entry 1 用一个合法段式 PTE 结束, 这个 PTE 同时覆盖 entry 0;
        // entry 0 还在弹出寄存器里, 它的输出必须从"缺页"更新成"正常 pte_hit"
        begin
            SDPWU_FINISH_t fin_ok_h;
            fin_ok_h = mk_finish(4'd1, 1'b1, {13'h060, 5'd3}, 5'd5,
                                 11'h599, 11'h2aa, 10'h0ee, 23'h05000, '0);
            finish_pulse(fin_ok_h, 1'b1, 1'b1,
                         mk_fill({13'h060, 5'd3}, 5'd5,
                                 11'h599, 11'h2aa, 10'h0ee, 23'h05000));
        end

        chk("entry 0 被后来的 PTE 命中", (dut.item[0].pte_hit === 1'b1));
        chk("持有中的 pop_item.pte_hit 跟着更新", (sdmq_pop_item.pte_hit === 1'b1));
        chk("持有中的 pop_item.pte_hit_s_pfn 跟着更新",
            (sdmq_pop_item.pte_hit_s_pfn === 23'h05000));
        chk("持有中的 pop_item.page_walk_err 保留原值",
            (sdmq_pop_item.page_walk_err[SDMQ_RSP_ERR_PAGE_FAULT_BIT] === 1'b1));

        // 握手时按 pte_hit 响应 (err 字段保留, 但优先级 pte_hit 更高)
        pop_handshake();
        chk("entry 0 弹出后 valid 清 0", (dut.valid_vec[0] === 1'b0));

        wait_pop_valid();
        check_pop_item(ID_H, PA_H, 1'b1, 1'b0, 1'b1, '0);
        chk("pop entry 1 pte_hit_s_pfn", (sdmq_pop_item.pte_hit_s_pfn === 23'h05000));
        pop_handshake();
        chk("第三点五段结束后计数为 0", (dut.occupy_cnt === '0));

        // ==================================================================
        // 4) 将满门限 + inv_all + 按年龄排空
        // ==================================================================
        $display("");
        $display("--------------------------------------------------------------");
        $display("4) 15 个条目的将满门限 / inv_all / 按年龄排空");

        // 每装填一笔就 inv_all, 让条目马上变成 flushed, 不会被 Page Walk 选择器抓走
        for (int i = 0; i < 15; i++) begin
            logic [PA_WIDTH-1:0]     pa_i;
            logic [REQ_ID_WIDTH-1:0] id_i;

            pa_i = {13'(13'h050 + i), 5'd0, 30'h0};
            id_i = REQ_ID_WIDTH'(8'h40 + i);

            miss_and_flush_all(pa_i, id_i);

            chk($sformatf("entry %0d valid", i), (dut.valid_vec[i] === 1'b1));
            chk($sformatf("entry %0d flushed", i), (dut.item[i].flushed === 1'b1));
            chk($sformatf("entry %0d req_id", i), (dut.item[i].req_id === id_i));
            chk($sformatf("entry %0d req_pa", i), (dut.item[i].req_pa === pa_i[PA_MEM_WIDTH-1:0]));

            if (i < 14) begin
                chk($sformatf("entry %0d 后 almost_full 仍为 0", i), (almost_full === 1'b0));
            end
            else begin
                chk("第 15 个条目后 almost_full 拉高", (almost_full === 1'b1));
            end
        end

        repeat (2) tick();
        chk("全部 flushed 后没有 pw_valid", (sdmq_pw_valid === 1'b0));
        chk("计数为 15", (dut.occupy_cnt === 5'd15));

        // 排空: 15 个条目按年龄顺序弹出, 每个都是 flushed 响应
        @(posedge clk);
        sdmq_pop_ready <= 1'b1;

        for (int i = 0; i < 15; i++) begin
            logic [PA_WIDTH-1:0]     pa_i;
            logic [REQ_ID_WIDTH-1:0] id_i;

            pa_i = {13'(13'h050 + i), 5'd0, 30'h0};
            id_i = REQ_ID_WIDTH'(8'h40 + i);

            @(negedge clk);
            chk($sformatf("排空第 %0d 笔 pop_valid", i), (sdmq_pop_valid === 1'b1));
            if (sdmq_pop_valid === 1'b1) begin
                check_pop_item(id_i, pa_i, 1'b0, 1'b1, 1'b0, '0);
            end
            @(posedge clk);
        end

        @(negedge clk);
        chk("排空后 pop_valid 为 0", (sdmq_pop_valid === 1'b0));
        sdmq_pop_ready <= 1'b0;
        repeat (2) tick();
        chk("排空后计数为 0", (dut.occupy_cnt === '0));
        chk("排空后 almost_full 为 0", (almost_full === 1'b0));

        // ==================================================================
        $display("");
        $display("--------------------------------------------------------------");
        $display("%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "sdmq 单元自检失败: %0d 条", errors);
        end
        $finish;
    end

endmodule

`default_nettype wire
