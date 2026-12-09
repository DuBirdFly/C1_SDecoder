`default_nettype none

`timescale 1ns/1ps

// sdtlb_tag_item 单元自检: 装填 (fill) 与置无效 (flush) 的行为.
//
// 注意: 装填和置无效不允许同拍 —— 顶层用 flush_busy 把"写阵列那拍"的在途装填门掉,
//       条目层也有断言 a_flush_sel_fill_exclusive 兜底, 所以本 tb 只测顺序发生的组合.
//
// 本 tb 的次序: 只装填 -> 只置无效 -> flush_sel 不匹配 (不清) -> flush_all (清) -> 再装填恢复命中.
module tb_sdtlb_tag_item;

    import sdecoder_pkg::*;

    localparam logic [PA_BASE_WIDTH-1:0] TAG_A    = {12'h100, 5'd8};
    localparam logic [PA_UP_WIDTH-1:0]   TAG_A_UP = 5'd8;
    localparam logic [PA_BASE_WIDTH-1:0] TAG_B    = {12'h200, 5'd8};   // 与 TAG_A 不同段高位
    localparam logic [PA_UP_WIDTH-1:0]   TAG_B_UP = 5'd8;

    logic                       clk;
    logic                       rst_n;

    // 查表端口 (item 里命中是组合输出, 没有打拍)
    logic                       cam0_req_en;
    logic [PA_WIDTH-1:0]        cam0_req_pa;
    logic                       cam0_hit;
    logic                       cam1_req_en;
    logic [PA_WIDTH-1:0]        cam1_req_pa;
    logic                       cam1_hit;

    // 装填 (本拍有效, 本拍写 Latch)
    logic                       fill_en;
    logic [PA_BASE_WIDTH-1:0]   fill_pa_base;
    logic [PA_UP_WIDTH-1:0]     fill_pa_up;

    // 置无效 (flush_en 是总使能, flush_all / flush_sel 只在它有效的当拍起作用)
    logic                       flush_en;
    logic                       flush_all;
    logic                       flush_sel;
    logic [PA_BASE_WIDTH-1:0]   flush_sel_pa;

    SDTLB_TAG_ITEM_t            tag_item;
    logic                       tag_valid;

    int unsigned checks = 0;
    int unsigned errors = 0;

    crg #(
        .CLK_FREQ ( 2_500 )
    ) u_crg (
        .clk     (clk      ),
        .rst_n   (rst_n    )
    );

    sdtlb_tag_item dut (
        .clk              (clk            ),
        .rst_n            (rst_n          ),

        .cam0_req_en      (cam0_req_en    ),
        .cam0_req_pa      (cam0_req_pa    ),
        .cam0_hit         (cam0_hit       ),

        .cam1_req_en      (cam1_req_en    ),
        .cam1_req_pa      (cam1_req_pa    ),
        .cam1_hit         (cam1_hit       ),

        .fill_en       (fill_en     ),      // 整拍: 写 tag_valid
        .fill_en_icg   (fill_en     ),      // 半拍: 写 Latch (本 tb 没有 ICG, 直接同拍给)
        .fill_pa_base  (fill_pa_base),
        .fill_pa_up    (fill_pa_up  ),

        .flush_en         (flush_en       ),
        .flush_all        (flush_all      ),
        .flush_sel         (flush_sel       ),
        .flush_sel_pa         (flush_sel_pa       ),

        .tag_item         (tag_item       ),
        .tag_valid        (tag_valid      )
    );

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_sdtlb_tag_item, "+all");
        $display("===============================================");
    end
`endif

`ifdef DUMP_SVA
    initial begin
        $display("===============================================");
        $display("Dumping FSDB SVA");
        $fsdbDumpSVA(0, tb_sdtlb_tag_item);
        $display("===============================================");
    end
`endif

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

    // 请求一次装填 (拉高一拍)
    task automatic do_fill(
        input logic [PA_BASE_WIDTH-1:0] base,
        input logic [PA_UP_WIDTH-1:0]   up
    );
        wait_cycle();
        fill_pa_base <= base;
        fill_pa_up   <= up;
        fill_en      <= 1'b1;
        wait_cycle();                   // 这一沿写 Latch 并置 Valid
        fill_en <= 1'b0;
    endtask

    // 按地址置无效, 拉高一拍
    task automatic do_flush(input logic [PA_BASE_WIDTH-1:0] base);
        wait_cycle();
        flush_en     <= 1'b1;
        flush_sel_pa <= base;
        flush_sel    <= 1'b1;
        wait_cycle();                   // 这一沿清 Valid
        flush_en     <= 1'b0;
        flush_sel    <= 1'b0;
    endtask

    // 清所有条目 (flush_all), 拉高一拍
    task automatic do_flush_all();
        wait_cycle();
        flush_en  <= 1'b1;
        flush_all <= 1'b1;
        wait_cycle();                   // 这一沿清 Valid
        flush_en  <= 1'b0;
        flush_all <= 1'b0;
    endtask

    // 查一次表 (命中是组合输出, 在请求有效的那一拍取值)
    task automatic do_req(
        input  logic [PA_BASE_WIDTH-1:0] base,
        output logic                     hit
    );
        wait_cycle();
        cam0_req_pa <= {base, {(PA_WIDTH-PA_BASE_WIDTH){1'b0}}};
        cam0_req_en <= 1'b1;
        wait_cycle();                   // 请求有效的一拍
        hit = cam0_hit;
        cam0_req_en <= 1'b0;
    endtask

    logic hit;

    initial begin
        cam0_req_en  = 1'b0;
        cam0_req_pa  = '0;
        cam1_req_en  = 1'b0;
        cam1_req_pa  = '0;
        fill_en      = 1'b0;
        fill_pa_base = '0;
        fill_pa_up   = '0;
        flush_en     = 1'b0;
        flush_all    = 1'b0;
        flush_sel    = 1'b0;
        flush_sel_pa = '0;
        hit          = 1'b0;

        wait (rst_n === 1'b1);
        repeat (10) wait_cycle();

        // ====================================================================
        // 只装填 -> 条目有效, 查表命中
        do_fill(TAG_A, TAG_A_UP);
        chk("只装填: Valid = 1", tag_valid === 1'b1);
        chk("只装填: tag 内容正确", (tag_item.pa_base === TAG_A) && (tag_item.pa_up === TAG_A_UP));
        do_req(TAG_A, hit);
        chk("只装填: 查表命中", hit === 1'b1);

        // ====================================================================
        // 只置无效 -> 条目无效, 查表不命中
        do_flush(TAG_A);
        chk("只置无效: Valid = 0", tag_valid === 1'b0);
        do_req(TAG_A, hit);
        chk("只置无效: 查表不命中", hit === 1'b0);

        // ====================================================================
        // flush_sel 地址不匹配 -> 有效条目保持不变
        do_fill(TAG_A, TAG_A_UP);
        do_flush(TAG_B);
        chk("flush_sel 不匹配: Valid 保持 1", tag_valid === 1'b1);
        do_req(TAG_A, hit);
        chk("flush_sel 不匹配: 仍然命中", hit === 1'b1);

        // ====================================================================
        // flush_all -> 有效条目被清掉
        do_flush_all();
        chk("flush_all: Valid = 0", tag_valid === 1'b0);
        do_req(TAG_A, hit);
        chk("flush_all: 查表不命中", hit === 1'b0);

        // 装填通路没被破坏: 清空后再来一次普通装填仍能命中
        do_fill(TAG_A, TAG_A_UP);
        do_req(TAG_A, hit);
        chk("清空后再装填: 恢复命中", (tag_valid === 1'b1) && (hit === 1'b1));

        $display("\n%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "sdtlb_tag_item 单元自检失败: %0d 条", errors);
        end
        $finish;
    end

endmodule

`default_nettype wire
