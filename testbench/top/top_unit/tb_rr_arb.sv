`default_nettype none

`timescale 1ns/1ps

// sdecoder_rr_arb 单元自检 (不使用 UVM)
//
// 检查项:
//   1. 复位后指针在 0 路; en = 0 时不授权, 且指针保持;
//   2. 全请求时从 0 路开始一路一路轮转;
//   3. 请求有空洞时跳过没请求的路, 并正确回绕;
//   4. 轮转中途拉低 en, 指针保持, 恢复后从原处继续;
//   5. N = 1 的边界 (指针宽度退化) 也能正确授权;
//   6. 随机 req / en 逐拍与参考模型比对.
//
// 时序口径: 激励在 negedge clk 更新, 在 posedge clk 的 active region 采 DUT 的组合输出
// (此时本沿的 NBA 还没更新 ptr), 与参考模型同拍比对; tb 内不使用 #NUM 延时.
module tb_rr_arb;

    localparam int unsigned N             = 4;
    localparam int unsigned RANDOM_ROUNDS = 300;

    logic           clk;
    logic           rst_n;

    logic           en;
    logic [N-1:0]   req;
    logic [N-1:0]   grant;

    // N = 1 边界实例
    logic           en_n1;
    logic           req_n1;
    logic           grant_n1;

    int unsigned    checks = 0;
    int unsigned    errors = 0;

    // 参考模型: 本拍的最高优先级路号 (行为口径, 与 RTL 的 mask 实现无关)
    int unsigned    ptr_exp = 0;

    crg_model u_crg (
        .clk   (clk  ),
        .rst_n (rst_n)
    );

    sdecoder_rr_arb #(
        .N (N)
    ) dut (
        .clk   (clk  ),
        .rst_n (rst_n),
        .en    (en   ),
        .req   (req  ),
        .grant (grant)
    );

    sdecoder_rr_arb #(
        .N (1)
    ) dut_n1 (
        .clk   (clk     ),
        .rst_n (rst_n   ),
        .en    (en_n1   ),
        .req   (req_n1  ),
        .grant (grant_n1)
    );

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_rr_arb, "+all");
        $display("===============================================");
    end
`endif

`ifdef DUMP_SVA
    initial begin
        $display("===============================================");
        $display("Dumping FSDB SVA");
        $fsdbDumpSVA(0, tb_rr_arb);
        $display("===============================================");
    end
`endif

    task automatic chk(input string name, input logic cond, input bit print_ok = 1'b1);
        checks++;
        if (!cond) begin
            errors++;
            $display("[ERROR] @%0t: %s", $realtime, name);
        end
        else if (print_ok) begin
            $display("ok   %s", name);
        end
    endtask

    // 比对一拍的主实例授权, 失败时把 en / req / 期望值一起打出来
    task automatic chk_grant(
        input string        name,
        input logic [N-1:0] got,
        input logic [N-1:0] exp,
        input logic         en_v,
        input logic [N-1:0] req_v,
        input bit           print_ok
    );
        checks++;
        if (got !== exp) begin
            errors++;
            $display(
                "[ERROR] @%0t: %s: grant = 0b%b, 期望 0b%b (en = 0b%b, req = 0b%b)",
                $realtime, name, got, exp, en_v, req_v
            );
        end
        else if (print_ok) begin
            $display("ok   %s: en = 0b%b, req = 0b%b -> grant = 0b%b", name, en_v, req_v, got);
        end
    endtask

    // 驱动一拍并自检
    //   1. 参考模型按当前 ptr_exp 算出本拍期望的 grant, 并推进 ptr_exp;
    //   2. negedge clk 更新激励, 下一个 posedge clk 采 DUT 的组合输出比对;
    //   3. 附带检查 N = 1 实例 (只有 1 路请求, en = 1 时必授权).
    // 任务从 posedge 返回, 每拍调用一次.
    task automatic step(
        input logic         en_v,
        input logic [N-1:0] req_v,
        input string        name,
        input bit           print_ok = 1'b0
    );
        logic [N-1:0] grant_exp;
        logic         req_n1_v;
        logic         grant_n1_exp;

        // 参考模型: 从 ptr_exp 起循环扫描, 取第一个有请求的路; en = 0 时不授权
        grant_exp = '0;
        for (int i = 0; i < N; i++) begin
            int unsigned idx;
            idx = (ptr_exp + i) % N;
            if ((grant_exp == '0) && req_v[idx]) begin
                grant_exp[idx] = 1'b1;
            end
        end
        if (!en_v) begin
            grant_exp = '0;
        end

        // 参考模型的指针推进 (与 RTL 的轮转口径一致: 授权成功才推进到被授权路的下一位)
        if (en_v && (|req_v)) begin
            for (int i = 0; i < N; i++) begin
                if (grant_exp[i]) begin
                    ptr_exp = (i + 1) % N;
                end
            end
        end

        req_n1_v     = ^req_v;
        grant_n1_exp = en_v && req_n1_v;

        @(negedge clk);
        en     <= en_v;
        req    <= req_v;
        en_n1  <= en_v;
        req_n1 <= req_n1_v;

        @(posedge clk);
        chk_grant(name, grant, grant_exp, en_v, req_v, print_ok);
        chk(
            $sformatf("%s (N=1): en = 0b%b, req = 0b%b, 期望 grant = 0b%b", name, en_v, req_n1_v, grant_n1_exp),
            (grant_n1 === grant_n1_exp),
            print_ok
        );
    endtask

    initial begin
        en     = 1'b0;
        req    = '0;
        en_n1  = 1'b0;
        req_n1 = 1'b0;

        wait (rst_n === 1'b1);
        repeat (3) @(posedge clk);

        // ------------------------------------------------------------------
        // 复位 + en 门控
        step(1'b0, '0, "复位后 en=0, req=0", 1'b1);
        for (int i = 0; i < 3; i++) begin
            step(1'b0, '1, $sformatf("en=0 有请求也不授权 (第 %0d 拍)", i), 1'b1);
        end

        // en = 0 的这几拍指针不能动: 打开 en 后应该从 0 路开始
        step(1'b1, '1, "en=0 后指针仍在 0 路", 1'b1);

        // ------------------------------------------------------------------
        // 全请求轮转: 从 0 路开始 0 -> 1 -> 2 -> 3 -> 0 ...
        $display("");
        $display("--------------------------------------------------------------");
        $display("全请求轮转 (从 0 路开始)");
        for (int i = 1; i < 2 * N; i++) begin
            step(1'b1, '1, $sformatf("全请求轮转第 %0d 拍", i), 1'b1);
        end

        // ------------------------------------------------------------------
        // 请求有空洞 / 回绕 (2N 拍全请求后指针回到 0 路)
        $display("");
        $display("--------------------------------------------------------------");
        $display("请求有空洞 / 回绕");
        step(1'b1, 4'b0011, "ptr=0, req=0011 -> 给 0 路", 1'b1);
        step(1'b1, 4'b0010, "ptr=1, req=0010 -> 给 1 路", 1'b1);
        step(1'b1, 4'b0001, "ptr=2, req=0001 -> 回绕给 0 路", 1'b1);
        step(1'b1, 4'b1000, "ptr=1, req=1000 -> 跳过 1/2 路, 给 3 路", 1'b1);
        step(1'b1, 4'b1010, "ptr=0, req=1010 -> 给 1 路", 1'b1);
        step(1'b1, 4'b1010, "ptr=2, req=1010 -> 给 3 路", 1'b1);
        step(1'b1, '0, "req 全 0 -> 不授权, 指针保持", 1'b1);
        step(1'b1, 4'b1000, "req 全 0 后 ptr 仍在 0 路", 1'b1);

        // ------------------------------------------------------------------
        // 轮转中途拉低 en: 指针保持, 恢复后从原处继续
        $display("");
        $display("--------------------------------------------------------------");
        $display("轮转中途 en = 0");
        step(1'b1, '1, "继续全请求", 1'b1);                     // ptr=0 -> 给 0 路, ptr -> 1
        step(1'b0, '1, "中途 en=0 (第 1 拍)", 1'b1);           // 不授权, ptr 保持 1
        step(1'b0, '1, "中途 en=0 (第 2 拍)", 1'b1);
        step(1'b1, '1, "en 恢复后从 1 路继续", 1'b1);          // ptr=1 -> 给 1 路

        // ------------------------------------------------------------------
        // N = 1 边界实例: 只有 1 路请求, en = 1 时必授权
        //   注: dut_n1 的请求用主实例 req 的奇偶校验驱动, 4'b0111 的奇偶校验为 1
        $display("");
        $display("--------------------------------------------------------------");
        $display("N = 1 边界实例");
        step(1'b1, 4'b0111, "N=1 实例: en=1, 有请求", 1'b1);
        step(1'b0, 4'b0111, "N=1 实例: en=0, 有请求", 1'b1);

        // ------------------------------------------------------------------
        // 随机激励: 与参考模型逐拍比对
        $display("");
        $display("--------------------------------------------------------------");
        $display("随机激励: %0d 拍", RANDOM_ROUNDS);
        for (int i = 0; i < RANDOM_ROUNDS; i++) begin
            logic         en_v;
            logic [N-1:0] req_v;

            en_v  = $urandom_range(0, 1);
            req_v = $urandom_range(0, (1 << N) - 1);
            // 偶尔来一拍全请求, 把轮转顺序也跑到
            if ((i % 17) == 0) begin
                req_v = '1;
            end
            step(en_v, req_v, $sformatf("随机第 %0d 拍", i));
        end

        // ------------------------------------------------------------------
        $display("\n--------------------------------------------------------------");
        $display("%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "sdecoder_rr_arb 单元自检失败: %0d 条", errors);
        end
        $finish;
    end

endmodule

`default_nettype wire
