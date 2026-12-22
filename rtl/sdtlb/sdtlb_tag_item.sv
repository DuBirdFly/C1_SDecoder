`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// 装填的波形示意
//   - "X" 表示不关心
//   - "?" 表示输出不可信
//   - 数字表示 bus 的不同取值 (4/5 就是前后两笔装填写进去的值)
//
// clk              __/‾‾\__/‾‾\__/‾‾\__/‾‾\__/‾‾\__/‾‾\__
// fill_en          __/‾‾‾‾‾\___________/‾‾‾‾‾\___________
// fill_en_icg      ________/‾‾\______________/‾‾\________
// fill_tag_item    X.......4.....X...........5.....X.....
// tag_valid(ff)    ________/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾
// tag_item(latch)  X.......???4..............???5........
// camN_req_match   X.......???????___________???????_____
// flush_sel_match  X.......???????___________???????_____
//
// 注: camN_req_match 和 flush_sel_match 的 "?" 长度大概率大于 1 拍, 其中包括
// 半拍 latch 写入, 以及半拍的 CAM 组合逻辑比较. 所以需要断言 fill_en_icg
// 所在的整拍都没有进行 camN_req_en 或 flush_sel 查表 (因为此时 camN_req_match
// 和 flush_sel_match 都不可信)

module sdtlb_tag_item
import sdecoder_pkg::*;
(
    input  logic                        clk,
    input  logic                        rst_n,

    // 查表端口 0 (CAM0)
    input  logic                        cam0_req_en,
    input  logic [PA_WIDTH-1:0]         cam0_req_pa,
    output logic                        cam0_hit,

    // 查表端口 1 (CAM1)
    input  logic                        cam1_req_en,
    input  logic [PA_WIDTH-1:0]         cam1_req_pa,
    output logic                        cam1_hit,

    // 装填写入
    input  logic                        fill_en,        // 整拍: 写 tag_valid (FF)
    input  logic                        fill_en_icg,    // 半拍: 写 tag_item (Latch)
    input  SDTLB_TAG_ITEM_t             fill_tag_item,

    // 置无效 (刷新) 请求
    input  logic                        flush_en,
    input  logic                        flush_all,
    input  logic                        flush_sel,
    input  logic [PA_BASE_WIDTH-1:0]    flush_sel_pa,

    // 条目内容输出
    output SDTLB_TAG_ITEM_t             tag_item,
    output logic                        tag_valid
);

    wire cam0_req_match;
    wire cam1_req_match;
    wire flush_sel_match;

    wire cam0_req_match_high_equal;
    wire cam0_req_match_low_range;
    wire cam1_req_match_high_equal;
    wire cam1_req_match_low_range;
    wire flush_sel_match_high_equal;
    wire flush_sel_match_low_range;

    // flush_sel_pa 是 PA[47:30] 形式, 拼成全宽 PA 以复用全宽匹配模块 (低 30 位不参与比较)
    wire [PA_WIDTH-1:0] flush_sel_pa_full = {flush_sel_pa, {PA_BASE_LSB{1'b0}}};

    sdecoder_pa_match_high_equal u_cam0_match_high_equal (
        .pa_base     (tag_item.pa_base),
        .pa          (cam0_req_pa),
        .match       (cam0_req_match_high_equal)
    );

    sdecoder_pa_match_low_range u_cam0_match_low_range (
        .pa_base     (tag_item.pa_base),
        .pa_up       (tag_item.pa_up),
        .pa          (cam0_req_pa),
        .match       (cam0_req_match_low_range)
    );

    assign cam0_req_match = cam0_req_match_high_equal & cam0_req_match_low_range;

    sdecoder_pa_match_high_equal u_cam1_match_high_equal (
        .pa_base     (tag_item.pa_base),
        .pa          (cam1_req_pa),
        .match       (cam1_req_match_high_equal)
    );

    sdecoder_pa_match_low_range u_cam1_match_low_range (
        .pa_base     (tag_item.pa_base),
        .pa_up       (tag_item.pa_up),
        .pa          (cam1_req_pa),
        .match       (cam1_req_match_low_range)
    );

    assign cam1_req_match = cam1_req_match_high_equal & cam1_req_match_low_range;

    sdecoder_pa_match_high_equal u_flush_match_high_equal (
        .pa_base     (tag_item.pa_base),
        .pa          (flush_sel_pa_full),
        .match       (flush_sel_match_high_equal)
    );

    sdecoder_pa_match_low_range u_flush_match_low_range (
        .pa_base     (tag_item.pa_base),
        .pa_up       (tag_item.pa_up),
        .pa          (flush_sel_pa_full),
        .match       (flush_sel_match_low_range)
    );

    assign flush_sel_match = flush_sel_match_high_equal & flush_sel_match_low_range;

    // 同拍 flush + fill: 置无效优先, 本次装填丢弃.
    // note: flush 分支刻意不带 tag_valid, 否则条目当前 !valid 时 flush 分支不会被选中
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tag_valid <= 1'b0;
        end
        else if (flush_en & (flush_all | (flush_sel & flush_sel_match))) begin
            tag_valid <= 1'b0;
        end
        else if (fill_en) begin
            tag_valid <= 1'b1;
        end
    end

    // always_latch 使用 "<=" 符号进行赋值, 见 <<IEEE-1800-2023>> 9.2.2.3 Latched logic always_latch procedure
    always_latch begin
        if (fill_en_icg) begin
            tag_item <= fill_tag_item;
        end
    end

    assign cam0_hit = cam0_req_en && tag_valid && cam0_req_match;
    assign cam1_hit = cam1_req_en && tag_valid && cam1_req_match;

`ifdef SDECODER_RTL_ASSERTIONS_ALL_EN
    // fill_en 装填的当拍, 不允许 cam (因为 Latch 正在被写、camN_req_match 的比较结果不可信)
    // 装填在途那几拍由外层 camN_req_ready 握手挡住, 这里只查条目自己看到的使能
    `assert_clk(a_fill_cam_exclusive,      (fill_en |-> !(cam0_req_en || cam1_req_en)))
    `assert_clk(a_fill_next_cam_exclusive, (fill_en |=> !(cam0_req_en || cam1_req_en)))

    // flush_sel 置无效的当拍, 不允许 fill (因为 Latch flush_sel_match 的比较结果不可信)
    `assert_clk(a_flush_sel_fill_exclusive, (flush_en & flush_sel) |-> !fill_en)

    // 给 sdtlb_tag_items 模块用的
    wire flush_match_for_assert = tag_valid & flush_en & flush_sel & flush_sel_match;
`endif

endmodule

`default_nettype wire
