`default_nettype none

`timescale 1ns/1ps

// sdecoder_icg 的波形 tb (不做自检, 只看波形)
//
// E 按 FF 口径驱动 (每个 posedge 之后才更新), 就是 RTL 里 fill_en_vector 的样子;
// sdecoder_icg 在低电平半拍采 E, 所以 Q 出在"下一拍"的高电平半拍:
//
//   CP   __/‾‾\__/‾‾\__/‾‾\__
//   E    ___/‾‾‾\____________   第 n 拍整拍有效
//   r_E  ___________/‾‾‾\____   低电平半拍采到
//   Q    _______________/‾‾\__ 第 n+1 拍的高电平半拍
//
// 激励: 单拍脉冲 -> 连续两拍 -> 隔一拍的脉冲 -> 连续三拍, 方便对照 Q 的位置
module tb_icg;

    logic CP;
    logic E;
    logic Q;

    crg_model #(
        .CLK_FREQ ( 100 )           // 10 ns 周期, 波形好认
    ) u_crg (
        .clk   (CP  ),
        .rst_n ()
    );

    sdecoder_icg dut (
        .CP (CP),
        .E  (E ),
        .Q  (Q )
    );

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_icg, "+all");
        $display("===============================================");
    end
`endif

    // E 按拍给出: 等到 posedge 之后再更新, 和 RTL 里 FF 输出的使能一致
    task automatic set_e(input logic v);
        @(posedge CP);
        E <= v;
    endtask

    initial begin
        E = 1'b0;
        wait (CP === 1'b1);
        repeat (2) @(posedge CP);

        // 1) 单拍脉冲: Q 应该在下一拍的高电平半拍
        set_e(1'b1);
        set_e(1'b0);

        // 2) 连续两拍: Q 在后面两拍的高电平半拍
        set_e(1'b1);
        set_e(1'b1);
        set_e(1'b0);

        // 3) 隔一拍的脉冲
        set_e(1'b0);
        set_e(1'b1);
        set_e(1'b0);

        // 4) 连续三拍
        set_e(1'b1);
        set_e(1'b1);
        set_e(1'b1);
        set_e(1'b0);

        repeat (4) @(posedge CP);
        $display("tb_icg done");
        $finish;
    end

    // 每拍在沿后 1 ns 打印一行 (此时本沿的 NBA 已更新), 方便和波形对照
    always @(posedge CP) begin
        #1;
        $display("@%0t CP=%b E=%b r_E=%b Q=%b", $realtime, CP, E, dut.r_E, Q);
    end

endmodule

`default_nettype wire
