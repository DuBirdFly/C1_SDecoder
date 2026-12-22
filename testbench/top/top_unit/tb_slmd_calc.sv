`default_nettype none

`timescale 1ns/1ps

// slmd_calc 单元自检 (不使用 UVM)
//
// 检查项:
//   1. FIFO_DEPTH = 3 时, SLA 计算正确, 输入到输出固定 2 拍;
//   2. 响应端 out_ready = 0 时, 浅 FIFO 能缓存在途数据, 容量 4 项
//      (3 项存储 + 1 项输出寄存), almost_full 在剩余 1 项时拉高;
//   3. 反压释放后, FIFO 按输入顺序输出, 不丢不重;
//   4. FIFO_DEPTH = 0 时, 只有 1 项输出寄存, 输入到输出固定 1 拍,
//      in_ready 按输出寄存器的可用性反压.

module tb_slmd_calc;

    import sdecoder_pkg::*;

    localparam FIFO_DEPTH = 3;

    typedef struct packed {
        SDTLB_REQ_ITEM_t                req_item;
        SDTLB_TAG_ITEM_t                tag_item;
        SDTLB_DATA_ITEM_t               data_item;
        logic [SLA_WIDTH-1:0]           sla;
        logic [SDMQ_RSP_ERR_WIDTH-1:0]  err;
        logic                           flushed;
    } EXP_ITEM_t;

    logic                           clk;
    logic                           rst_n;

    logic                           in_valid_v;
    SDTLB_REQ_ITEM_t                in_req_item_v;
    SDTLB_TAG_ITEM_t                in_tag_item_v;
    SDTLB_DATA_ITEM_t               in_data_item_v;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]  in_err_v;
    logic                           in_flushed_v;
    logic                           test_fifo_v;
    logic                           fifo_out_ready_v;
    logic                           reg_out_ready_v;

    logic                           in_valid;
    SDTLB_REQ_ITEM_t                in_req_item;
    SDTLB_TAG_ITEM_t                in_tag_item;
    SDTLB_DATA_ITEM_t               in_data_item;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]  in_err;
    logic                           in_flushed;
    logic                           test_fifo;
    logic                           fifo_out_ready;
    logic                           reg_out_ready;

    wire                            fifo_in_valid;
    wire                            reg_in_valid;

    logic                           fifo_in_ready;
    logic                           fifo_almost_full;
    logic                           fifo_out_valid;
    SDTLB_REQ_ITEM_t                fifo_out_req_item;
    SDTLB_TAG_ITEM_t                fifo_out_tag_item;
    SDTLB_DATA_ITEM_t               fifo_out_data_item;
    logic [SLA_WIDTH-1:0]           fifo_out_sla;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]  fifo_out_err;
    logic                           fifo_out_flushed;

    logic                           reg_in_ready;
    logic                           reg_almost_full;
    logic                           reg_out_valid;
    SDTLB_REQ_ITEM_t                reg_out_req_item;
    SDTLB_TAG_ITEM_t                reg_out_tag_item;
    SDTLB_DATA_ITEM_t               reg_out_data_item;
    logic [SLA_WIDTH-1:0]           reg_out_sla;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]  reg_out_err;
    logic                           reg_out_flushed;

    EXP_ITEM_t                      fifo_exp_q[$];
    EXP_ITEM_t                      reg_exp_q[$];
    int unsigned                    fifo_exp_cycle_q[$];
    int unsigned                    reg_exp_cycle_q[$];

    logic                           fifo_check_latency;
    logic                           reg_check_latency;
    int unsigned                    fifo_expected_latency;
    int unsigned                    reg_expected_latency;

    int unsigned                    checks = 0;
    int unsigned                    errors = 0;
    int unsigned                    cycle_cnt = 0;

    crg_model #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk     (clk    ),
        .rst_n   (rst_n  )
    );

    assign fifo_in_valid = in_valid && test_fifo;
    assign reg_in_valid  = in_valid && !test_fifo;

    slmd_calc #(
        .FIFO_DEPTH (FIFO_DEPTH)
    ) u_fifo (
        .clk                (clk                    ),
        .rst_n              (rst_n                  ),

        .in_valid           (fifo_in_valid          ),
        .in_ready           (fifo_in_ready          ),
        .almost_full        (fifo_almost_full       ),
        .in_req_item        (in_req_item            ),
        .in_tag_item        (in_tag_item            ),
        .in_data_item       (in_data_item           ),
        .in_err             (in_err                 ),
        .in_flushed         (in_flushed             ),

        .out_valid          (fifo_out_valid         ),
        .out_ready          (fifo_out_ready         ),
        .out_req_item       (fifo_out_req_item      ),
        .out_tag_item       (fifo_out_tag_item      ),
        .out_data_item      (fifo_out_data_item     ),
        .out_sla            (fifo_out_sla           ),
        .out_err            (fifo_out_err           ),
        .out_flushed        (fifo_out_flushed       )
    );

    slmd_calc #(
        .FIFO_DEPTH (0)
    ) u_reg (
        .clk                (clk                    ),
        .rst_n              (rst_n                  ),

        .in_valid           (reg_in_valid           ),
        .in_ready           (reg_in_ready           ),
        .almost_full        (reg_almost_full        ),
        .in_req_item        (in_req_item            ),
        .in_tag_item        (in_tag_item            ),
        .in_data_item       (in_data_item           ),
        .in_err             (in_err                 ),
        .in_flushed         (in_flushed             ),

        .out_valid          (reg_out_valid          ),
        .out_ready          (reg_out_ready          ),
        .out_req_item       (reg_out_req_item       ),
        .out_tag_item       (reg_out_tag_item       ),
        .out_data_item      (reg_out_data_item      ),
        .out_sla            (reg_out_sla            ),
        .out_err            (reg_out_err            ),
        .out_flushed        (reg_out_flushed        )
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

    function automatic EXP_ITEM_t make_exp_item(
        input SDTLB_REQ_ITEM_t                  req_item,
        input SDTLB_TAG_ITEM_t                  tag_item,
        input SDTLB_DATA_ITEM_t                 data_item,
        input logic [SDMQ_RSP_ERR_WIDTH-1:0]    err,
        input logic                             flushed
    );
        EXP_ITEM_t              item;
        logic [S_PFN_WIDTH-1:0] sla_base;

        sla_base = data_item.s_pfn + req_item.pa[PA_BASE_LSB +: PA_UP_WIDTH] - tag_item.pa_base[PA_UP_WIDTH-1:0];

        item.req_item  = req_item;
        item.tag_item  = tag_item;
        item.data_item = data_item;
        item.sla       = {sla_base, req_item.pa[PA_BASE_LSB-1:0]};
        item.err       = err;
        item.flushed   = flushed;
        return item;
    endfunction

    task automatic check_item(
        input string                                name,
        input EXP_ITEM_t                            exp,
        input SDTLB_REQ_ITEM_t                      req_item,
        input SDTLB_TAG_ITEM_t                      tag_item,
        input SDTLB_DATA_ITEM_t                     data_item,
        input logic [SLA_WIDTH-1:0]                 sla,
        input logic [SDMQ_RSP_ERR_WIDTH-1:0]        err,
        input logic                                 flushed
    );
        EXP_ITEM_t got;

        got.req_item  = req_item;
        got.tag_item  = tag_item;
        got.data_item = data_item;
        got.sla       = sla;
        got.err       = err;
        got.flushed   = flushed;

        checks++;
        if (got !== exp) begin
            errors++;
            $display("[ERROR] @%0t: %s: got id=%0h sla=%0h, exp id=%0h sla=%0h",
                     $realtime, name, got.req_item.id, got.sla, exp.req_item.id, exp.sla);
        end
        else begin
            $display("ok   %s: id=%0h sla=%0h", name, got.req_item.id, got.sla);
        end
    endtask

    // 每个 step: negedge 更新激励, posedge (active region) 检查当拍握手.
    // 组合量 (in_ready / almost_full) 与寄存输出都按当拍采样, 不依赖 #NUM 延时.
    task automatic step();
        @(negedge clk);
        in_valid         <= in_valid_v;
        in_req_item      <= in_req_item_v;
        in_tag_item      <= in_tag_item_v;
        in_data_item     <= in_data_item_v;
        in_err           <= in_err_v;
        in_flushed       <= in_flushed_v;
        test_fifo        <= test_fifo_v;
        fifo_out_ready   <= fifo_out_ready_v;
        reg_out_ready    <= reg_out_ready_v;

        @(posedge clk);

        if (fifo_out_valid && fifo_out_ready) begin
            if (fifo_exp_q.size() == 0) begin
                errors++;
                $display("[ERROR] @%0t: FIFO 出现多余输出", $realtime);
            end
            else begin
                EXP_ITEM_t exp;
                int unsigned push_cycle;
                exp = fifo_exp_q.pop_front();
                push_cycle = fifo_exp_cycle_q.pop_front();
                check_item("FIFO 响应", exp, fifo_out_req_item, fifo_out_tag_item,
                           fifo_out_data_item, fifo_out_sla, fifo_out_err,
                           fifo_out_flushed);
                if (fifo_check_latency) begin
                    checks++;
                    if ((cycle_cnt - push_cycle) != fifo_expected_latency) begin
                        errors++;
                        $display("[ERROR] @%0t: FIFO 延迟 %0d 拍, 期望 %0d 拍",
                                 $realtime, cycle_cnt - push_cycle, fifo_expected_latency);
                    end
                end
            end
        end

        if (fifo_in_valid && fifo_in_ready) begin
            EXP_ITEM_t exp;
            exp = make_exp_item(in_req_item, in_tag_item, in_data_item, in_err, in_flushed);
            fifo_exp_q.push_back(exp);
            fifo_exp_cycle_q.push_back(cycle_cnt);
        end

        if (reg_out_valid && reg_out_ready) begin
            if (reg_exp_q.size() == 0) begin
                errors++;
                $display("[ERROR] @%0t: REG 出现多余输出", $realtime);
            end
            else begin
                EXP_ITEM_t exp;
                int unsigned push_cycle;
                exp = reg_exp_q.pop_front();
                push_cycle = reg_exp_cycle_q.pop_front();
                check_item("REG 响应", exp, reg_out_req_item, reg_out_tag_item,
                           reg_out_data_item, reg_out_sla, reg_out_err,
                           reg_out_flushed);
                if (reg_check_latency) begin
                    checks++;
                    if ((cycle_cnt - push_cycle) != reg_expected_latency) begin
                        errors++;
                        $display("[ERROR] @%0t: REG 延迟 %0d 拍, 期望 %0d 拍",
                                 $realtime, cycle_cnt - push_cycle, reg_expected_latency);
                    end
                end
            end
        end

        if (reg_in_valid && reg_in_ready) begin
            EXP_ITEM_t exp;
            exp = make_exp_item(in_req_item, in_tag_item, in_data_item, in_err, in_flushed);
            reg_exp_q.push_back(exp);
            reg_exp_cycle_q.push_back(cycle_cnt);
        end

        cycle_cnt++;
    endtask

    initial begin
        in_valid_v         = 1'b0;
        in_req_item_v      = '0;
        in_tag_item_v      = '0;
        in_data_item_v     = '0;
        in_err_v           = '0;
        in_flushed_v       = 1'b0;
        test_fifo_v        = 1'b1;
        fifo_out_ready_v   = 1'b1;
        reg_out_ready_v    = 1'b1;
        fifo_check_latency = 1'b0;
        reg_check_latency  = 1'b0;
        fifo_expected_latency = 2;
        reg_expected_latency  = 1;

        wait (rst_n === 1'b1);
        repeat (5) step();

        chk("复位后 FIFO in_ready = 1",    fifo_in_ready === 1'b1);
        chk("复位后 FIFO almost_full = 0", fifo_almost_full === 1'b0);
        chk("复位后 FIFO out_valid = 0",   fifo_out_valid === 1'b0);
        chk("复位后 REG in_ready = 1",     reg_in_ready === 1'b1);
        chk("复位后 REG almost_full = 0",  reg_almost_full === 1'b0);
        chk("复位后 REG out_valid = 0",    reg_out_valid === 1'b0);

        // ====================================================================
        // FIFO_DEPTH = 3: 基本延迟与 SLA
        // ====================================================================
        test_fifo_v           = 1'b1;
        fifo_out_ready_v      = 1'b1;
        reg_out_ready_v       = 1'b1;
        fifo_check_latency    = 1'b1;
        in_valid_v            = 1'b1;
        in_req_item_v.id      = 4'h3;
        in_req_item_v.pa      = '0;
        in_req_item_v.pa[34:30] = 5'd5;
        in_req_item_v.pa[29:0]  = 30'h1234567;
        in_tag_item_v.pa_base = '0;
        in_tag_item_v.pa_base[4:0] = 5'd2;
        in_tag_item_v.pa_up   = 5'd9;
        in_data_item_v.eid    = 11'h123;
        in_data_item_v.handle_id = 11'h456;
        in_data_item_v.handle_value = 10'h0ab;
        in_data_item_v.s_pfn  = 23'h100;
        in_err_v              = 4'h5;
        in_flushed_v          = 1'b1;
        step();

        in_valid_v = 1'b0;
        step();
        chk("FIFO 基本延迟第 1 拍 out_valid = 0", fifo_out_valid === 1'b0);
        step();
        chk("FIFO 基本输出已握手", fifo_exp_q.size() == 0);
        step();
        chk("FIFO 基本输出握手后 out_valid = 0", fifo_out_valid === 1'b0);
        fifo_check_latency = 1'b0;

        // ====================================================================
        // FIFO_DEPTH = 3: 反压时缓存在途数据
        //   4 项 = 3 项存储 + 1 项输出寄存
        // ====================================================================
        fifo_out_ready_v = 1'b0;
        reg_out_ready_v  = 1'b1;
        in_valid_v       = 1'b1;
        in_req_item_v.id = 4'h4;
        in_req_item_v.pa = '0;
        in_req_item_v.pa[34:30] = 5'd6;
        in_tag_item_v.pa_base = '0;
        in_tag_item_v.pa_base[4:0] = 5'd1;
        in_data_item_v.s_pfn = 23'h200;
        in_err_v         = '0;
        in_flushed_v     = 1'b0;
        step();
        chk("FIFO 反压: 第 1 项后 almost_full = 0", fifo_almost_full === 1'b0);
        chk("FIFO 反压: 第 1 项后 in_ready = 1",    fifo_in_ready === 1'b1);

        in_req_item_v.id = 4'h5;
        step();
        chk("FIFO 反压: 第 2 项后 almost_full = 0", fifo_almost_full === 1'b0);
        chk("FIFO 反压: 第 2 项后 in_ready = 1",    fifo_in_ready === 1'b1);

        in_req_item_v.id = 4'h6;
        step();
        chk("FIFO 反压: 第 3 项后 almost_full = 0", fifo_almost_full === 1'b0);
        chk("FIFO 反压: 第 3 项后 in_ready = 1",    fifo_in_ready === 1'b1);

        in_req_item_v.id = 4'h7;
        step();
        chk("FIFO 反压: 第 4 项后 almost_full = 1", fifo_almost_full === 1'b1);
        chk("FIFO 反压: 第 4 项后 in_ready = 1",    fifo_in_ready === 1'b1);

        // 第 5 项不应被接收 (FIFO 已满)
        in_req_item_v.id = 4'h8;
        step();
        chk("FIFO 反压: FIFO 满后 almost_full = 1", fifo_almost_full === 1'b1);
        chk("FIFO 反压: FIFO 满后 in_ready = 0",    fifo_in_ready === 1'b0);

        // 释放响应端, 按顺序排空 4 项
        in_valid_v        = 1'b0;
        fifo_out_ready_v  = 1'b1;
        repeat (5) step();
        chk("FIFO 反压: 4 项全部排空",       fifo_exp_q.size() == 0);
        chk("FIFO 反压: 排空后 out_valid = 0", fifo_out_valid === 1'b0);
        chk("FIFO 反压: 排空后 almost_full = 0", fifo_almost_full === 1'b0);
        chk("FIFO 反压: 排空后 in_ready = 1",    fifo_in_ready === 1'b1);

        // ====================================================================
        // FIFO_DEPTH = 0: 1 项输出寄存, 延迟 1 拍
        // ====================================================================
        test_fifo_v         = 1'b0;
        fifo_out_ready_v    = 1'b1;
        reg_out_ready_v     = 1'b1;
        reg_check_latency   = 1'b1;
        in_valid_v          = 1'b1;
        in_req_item_v.id    = 4'h9;
        in_req_item_v.pa    = '0;
        in_req_item_v.pa[34:30] = 5'd7;
        in_tag_item_v.pa_base = '0;
        in_tag_item_v.pa_base[4:0] = 5'd3;
        in_data_item_v.s_pfn = 23'h300;
        in_err_v            = 4'h2;
        in_flushed_v        = 1'b0;
        step();

        in_valid_v = 1'b0;
        step();
        chk("REG 基本输出已握手", reg_exp_q.size() == 0);
        step();
        chk("REG 基本输出握手后 out_valid = 0", reg_out_valid === 1'b0);
        reg_check_latency = 1'b0;

        // REG 反压: 输出寄存器满时 in_ready = 0
        reg_out_ready_v = 1'b0;
        in_valid_v      = 1'b1;
        in_req_item_v.id = 4'ha;
        step();

        in_req_item_v.id = 4'hb;
        step();
        chk("REG 反压: 输出寄存器满时 out_valid = 1", reg_out_valid === 1'b1);
        chk("REG 反压: 输出未取走时 in_ready = 0", reg_in_ready === 1'b0);
        chk("REG 反压: 第二项未被接收", reg_exp_q.size() == 1);

        in_valid_v        = 1'b0;
        reg_out_ready_v   = 1'b1;
        step();
        chk("REG 反压: 输出已握手", reg_exp_q.size() == 0);
        step();
        chk("REG 反压: 排空后 out_valid = 0", reg_out_valid === 1'b0);
        chk("REG 反压: 排空后 in_ready = 1",   reg_in_ready === 1'b1);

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
