`default_nettype none
`timescale 1ns/1ps

// sdpwu 单元自检 (不使用 UVM): start -> 访存读 -> finish 的基本流程
//   覆盖段式命中 / 页式命中 / L1 缺页 / L2 缺页 / L1/L2 读数据错误.
module tb_sdpwu;

    import sdecoder_pkg::*;
    import sdpwu_pkg::*;

    localparam int unsigned PWU = 1;
    localparam int unsigned CLK_PERIOD_NS = 10;

    logic clk;
    logic rst_n;

    logic [PA_WIDTH-1:0]                    sdt_l1_base = '0;
    logic [PW_ID_WIDTH-1:0]                 pw_mem_raddr_id;
    logic [PA_WIDTH-1:0]                    pw_mem_raddr;
    logic                                   pw_mem_raddr_valid;
    logic                                   pw_mem_raddr_ready = 0;
    logic [PW_ID_WIDTH-1:0]                 pw_mem_rdata_id = '0;
    logic [PW_RDATA_WIDTH-1:0]              pw_mem_rdata = '0;
    logic [PW_RDATA_ERR_WIDTH-1:0]          pw_mem_rdata_err = '0;
    logic                                   pw_mem_rdata_valid = 0;
    logic                                   pw_mem_rdata_ready;
    logic                                   pw_start_valid;
    logic                                   pw_start_ready = 0;
    SDPWU_START_t                           pw_start_item = '0;
    logic                                   pw_finish_ready = 0;
    logic                                   pw_finish_valid;
    SDPWU_FINISH_t                          pw_finish_item;

    crg_model #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk     (clk      ),
        .rst_n   (rst_n    )
    );

    sdpwu #(.PWU_ID(PWU)) dut (
        .clk                (clk                ),
        .rst_n              (rst_n              ),
        .sdt_l1_base        (sdt_l1_base        ),
        .pw_mem_raddr_id    (pw_mem_raddr_id    ),
        .pw_mem_raddr       (pw_mem_raddr       ),
        .pw_mem_raddr_valid (pw_mem_raddr_valid ),
        .pw_mem_raddr_ready (pw_mem_raddr_ready ),
        .pw_mem_rdata_id    (pw_mem_rdata_id    ),
        .pw_mem_rdata       (pw_mem_rdata       ),
        .pw_mem_rdata_err   (pw_mem_rdata_err   ),
        .pw_mem_rdata_valid (pw_mem_rdata_valid ),
        .pw_mem_rdata_ready (pw_mem_rdata_ready ),
        .pw_start_valid     (pw_start_valid     ),
        .pw_start_ready     (pw_start_ready     ),
        .pw_start_item      (pw_start_item      ),
        .pw_finish_ready    (pw_finish_ready    ),
        .pw_finish_valid    (pw_finish_valid    ),
        .pw_finish_item     (pw_finish_item     )
    );

    logic [7:0] mem [bit [PA_WIDTH-1:0]];

    task automatic mem_wr(input logic [PA_WIDTH-1:0] addr, input int nbytes,
                          input logic [127:0] data);
        for (int i = 0; i < nbytes; i++) begin
            mem[addr + i] = data[i*8 +: 8];
        end
    endtask

    function automatic logic [PW_RDATA_WIDTH-1:0] read_line(input logic [PA_WIDTH-1:0] addr);
        logic [PA_WIDTH-1:0] base;
        logic [PW_RDATA_WIDTH-1:0] w;
        base = {addr[PA_WIDTH-1:5], 5'b0};
        w = '0;
        for (int i = 0; i < PW_RDATA_WIDTH/8; i++) begin
            if (mem.exists(base + i)) begin
                w[i*8 +: 8] = mem[base + i];
            end
        end
        return w;
    endfunction

    function automatic logic [PA_WIDTH-1:0] make_pa(input logic [11:0] l1_idx,
                                                    input logic [PA_UP_WIDTH-1:0] up);
        return {1'b0, l1_idx, up, 30'h0};
    endfunction

    logic [PW_RDATA_ERR_WIDTH-1:0] l1_rd_err = '0;
    logic [PW_RDATA_ERR_WIDTH-1:0] l2_rd_err = '0;
    int errors = 0;

    // 完成一次 Page Walk: start -> 访存读 (最多 2 次) -> finish
    task automatic do_walk(input logic [PA_WIDTH-1:0] pa,
                           input logic [SDMQ_DEPTH-1:0] vec,
                           output SDPWU_FINISH_t got);
        logic [PA_WIDTH-1:0] addr;
        logic [PW_ID_WIDTH-1:0] id;
        logic [PW_RDATA_WIDTH-1:0] word;
        int timeout;
        int rd_cnt;

        rd_cnt = 0;

        // start 握手 (IDLE 时 pw_start_valid 恒为 1)
        @(negedge clk);
        if (pw_start_valid !== 1'b1) begin
            $display("FAIL: IDLE 时 pw_start_valid 不为 1");
            errors++;
        end
        pw_start_item.pa = pa;
        pw_start_item.sdmq_start_vector = vec;
        pw_start_ready = 1'b1;
        @(negedge clk);
        pw_start_ready = 1'b0;

        // 等待 raddr 或 finish
        timeout = 0;
        forever begin
            @(negedge clk);
            timeout++;
            if (timeout > 100) begin
                $display("FAIL: Page Walk 超时");
                errors++;
                return;
            end

            if (pw_finish_valid === 1'b1) begin
                got = pw_finish_item;
                pw_finish_ready = 1'b1;
                @(negedge clk);
                pw_finish_ready = 1'b0;
                return;
            end
            else if (pw_mem_raddr_valid === 1'b1) begin
                addr = pw_mem_raddr;
                id   = pw_mem_raddr_id;
                if (id !== PW_ID_WIDTH'(PWU)) begin
                    $display("FAIL: raddr_id=%0d, exp=%0d", id, PWU);
                    errors++;
                end
                pw_mem_raddr_ready = 1'b1;
                @(negedge clk);
                pw_mem_raddr_ready = 1'b0;

                if (pw_mem_rdata_ready !== 1'b1) begin
                    $display("FAIL: RD_DATA 状态 rdata_ready 不为 1");
                    errors++;
                end

                word = read_line(addr);
                pw_mem_rdata       = word;
                pw_mem_rdata_err   = (rd_cnt == 0) ? l1_rd_err : l2_rd_err;
                pw_mem_rdata_id    = PW_ID_WIDTH'(PWU);
                pw_mem_rdata_valid = 1'b1;
                @(negedge clk);
                pw_mem_rdata_valid = 1'b0;
                rd_cnt++;
            end
        end
    endtask

    task automatic run_case(input string name,
                            input logic [PA_WIDTH-1:0] pa,
                            input logic [SDMQ_DEPTH-1:0] vec,
                            input SDPWU_FINISH_t exp);
        SDPWU_FINISH_t got;
        do_walk(pa, vec, got);
        // err 非 0 时, 除 err 和 sdmq_start_vector 外的字段不可信
        if (got.err != '0) begin
            got.tag_item  = '0;
            got.data_item = '0;
        end
        if (got !== exp) begin
            $display("FAIL %s", name);
            $display("  got : %p", got);
            $display("  exp : %p", exp);
            errors++;
        end
        else begin
            $display("PASS %s", name);
        end
    endtask

    initial begin
        SDPWU_PTE_L1_t l1_pte;
        SDPWU_PTE_L2_t l2_pte;
        SDPWU_FINISH_t exp;
        logic [PA_WIDTH-1:0] l1_addr;
        logic [PA_WIDTH-1:0] l2_addr;
        logic [SDMQ_DEPTH-1:0] vec;

        wait (rst_n === 1'b1);
        @(negedge clk);

        sdt_l1_base = 48'h0000_0010_0000;   // 0x100000, 16B 对齐
        pw_mem_rdata_id = PW_ID_WIDTH'(PWU);

        // =================================================================
        // 1. 一级表段式命中, L1 条目在 32B 读数据的 slot 1
        // =================================================================
        l1_pte = '0;
        l1_pte.eid          = 11'h123;
        l1_pte.handle_id    = 11'h456;
        l1_pte.handle_value = 10'h2aa;
        l1_pte.s_pfn        = 23'h12345;
        l1_pte.seg_base     = 5'd3;
        l1_pte.seg_len      = 5'd2;
        l1_pte.type_bit     = 1'b1;
        l1_pte.valid        = 1'b1;
        l1_addr = 48'h0000_0010_0010;       // l1_idx=1, slot=1
        mem_wr(l1_addr, 16, l1_pte);

        vec = 16'hA5A5;
        exp = '0;
        exp.sdmq_start_vector = vec;
        exp.tag_item.pa_base  = {1'b0, 12'h001, 5'd3};
        exp.tag_item.pa_up    = 5'd5;
        exp.data_item.eid          = 11'h123;
        exp.data_item.handle_id    = 11'h456;
        exp.data_item.handle_value = 10'h2aa;
        exp.data_item.s_pfn        = 23'h12345;
        run_case("seg_hit_slot1", make_pa(12'h001, 5'd4), vec, exp);

        // =================================================================
        // 2. 二级表页式命中, L1 slot 0, L2 slot 3
        // =================================================================
        l1_pte = '0;
        l1_pte.l2_base = 45'h4000;          // L2 基址 = 0x20000
        l1_pte.valid   = 1'b1;
        l1_pte.type_bit = 1'b0;
        l1_addr = 48'h0000_0010_0000;       // l1_idx=0, slot=0
        mem_wr(l1_addr, 16, l1_pte);

        l2_pte = '0;
        l2_pte.eid          = 11'h0ab;
        l2_pte.handle_id    = 11'h0cd;
        l2_pte.handle_value = 10'h1ff;
        l2_pte.s_pfn        = 23'h54321;
        l2_pte.valid        = 1'b1;
        l2_addr = 48'h0000_0002_0000 + 48'd7 * 8;   // up=7 -> 0x20038, slot [4:3]=3
        mem_wr(l2_addr, 8, l2_pte);

        vec = 16'h5A5A;
        exp = '0;
        exp.sdmq_start_vector = vec;
        exp.tag_item.pa_base  = {13'h0000, 5'd7};
        exp.tag_item.pa_up    = 5'd7;
        exp.data_item.eid          = 11'h0ab;
        exp.data_item.handle_id    = 11'h0cd;
        exp.data_item.handle_value = 10'h1ff;
        exp.data_item.s_pfn        = 23'h54321;
        run_case("page_hit_slot3", make_pa(12'h000, 5'd7), vec, exp);

        // =================================================================
        // 3. 一级表 PTE 无效 (缺页)
        // =================================================================
        l1_pte = '0;
        l1_pte.valid = 1'b0;
        l1_pte.type_bit = 1'b1;
        l1_pte.seg_base = 5'd0;
        l1_pte.seg_len = 5'd3;
        l1_addr = 48'h0000_0010_0020;       // l1_idx=2, slot=0
        mem_wr(l1_addr, 16, l1_pte);

        vec = 16'h1111;
        exp = '0;
        exp.sdmq_start_vector = vec;
        exp.err = 4'b0001;                  // pw_pte_invalid
        run_case("l1_invalid", make_pa(12'h002, 5'd1), vec, exp);

        // =================================================================
        // 4. 二级表 PTE 无效 (缺页)
        // =================================================================
        l1_pte = '0;
        l1_pte.l2_base = 45'h4000;          // L2 基址 = 0x20000
        l1_pte.valid   = 1'b1;
        l1_pte.type_bit = 1'b0;
        l1_addr = 48'h0000_0010_0030;       // l1_idx=3, slot=1
        mem_wr(l1_addr, 16, l1_pte);

        l2_addr = 48'h0000_0002_0000 + 48'd5 * 8;   // up=5 -> 0x20028, slot 1
        l2_pte = '0;
        l2_pte.valid = 1'b0;
        mem_wr(l2_addr, 8, l2_pte);

        vec = 16'h2222;
        exp = '0;
        exp.sdmq_start_vector = vec;
        exp.err = 4'b0001;
        run_case("l2_invalid", make_pa(12'h003, 5'd5), vec, exp);

        // =================================================================
        // 5. 一级表读数据报 ctrl 错: 即使 PTE 有效也以错误结束
        // =================================================================
        l1_pte = '0;
        l1_pte.eid = 11'h7;
        l1_pte.s_pfn = 23'h777;
        l1_pte.seg_base = 5'd0;
        l1_pte.seg_len = 5'd7;
        l1_pte.type_bit = 1'b1;
        l1_pte.valid = 1'b1;
        l1_addr = 48'h0000_0010_0040;       // l1_idx=4, slot=0
        mem_wr(l1_addr, 16, l1_pte);

        vec = 16'h3333;
        l1_rd_err = 3'b100;
        exp = '0;
        exp.sdmq_start_vector = vec;
        exp.err = 4'b1000;                  // ctrl
        run_case("l1_read_err_ctrl", make_pa(12'h004, 5'd2), vec, exp);
        l1_rd_err = '0;

        // =================================================================
        // 6. 二级表读数据报 ecc 错
        // =================================================================
        l1_pte = '0;
        l1_pte.l2_base = 45'h4000;
        l1_pte.valid   = 1'b1;
        l1_pte.type_bit = 1'b0;
        l1_addr = 48'h0000_0010_0050;       // l1_idx=5, slot=1
        mem_wr(l1_addr, 16, l1_pte);

        l2_pte = '0;
        l2_pte.eid = 11'h123;
        l2_pte.s_pfn = 23'h456;
        l2_pte.valid = 1'b1;
        l2_addr = 48'h0000_0002_0000 + 48'd6 * 8;   // up=6 -> 0x20030, slot 2
        mem_wr(l2_addr, 8, l2_pte);

        vec = 16'h4444;
        l2_rd_err = 3'b010;
        exp = '0;
        exp.sdmq_start_vector = vec;
        exp.err = 4'b0100;                  // ecc
        run_case("l2_read_err_ecc", make_pa(12'h005, 5'd6), vec, exp);
        l2_rd_err = '0;

        // =================================================================
        // 7. 读 ctrl 错且返回数据 valid=0: 当前实现会同时置 ctrl 与 pte_invalid
        // =================================================================
        vec = 16'h5555;
        l1_rd_err = 3'b100;
        exp = '0;
        exp.sdmq_start_vector = vec;
        exp.err = 4'b1001;
        run_case("l1_invalid_with_ctrl_err", make_pa(12'h002, 5'd1), vec, exp);
        l1_rd_err = '0;

        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL (%0d errors)", errors);
        end
        $finish;
    end

    // 超时保护
    initial begin
        #(CLK_PERIOD_NS * 2000);
        $fatal(1, "tb_sdpwu 超时");
    end

endmodule

`default_nettype wire
