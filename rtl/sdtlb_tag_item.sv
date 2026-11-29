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
// tag_valid(ff)    ________/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾
// tag_item(latch)  X.......???4..............???5........
// camN_req_match   X.......???????___________???????_____
//
// 注: camN_req_match 的 "?" 长度大概率大于 1 拍, 其中包括半拍 latch 写入
//     以及半拍的 CAM 组合逻辑比较. 所以需要断言 fill_en_icg 所在的整拍
//     都不允许进行 camN_req_en 查表 (因为此时 camN_req_match 不可信)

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
    input  logic [PA_BASE_WIDTH-1:0]    fill_pa_base,
    input  logic [PA_UP_WIDTH-1:0]      fill_pa_up,

    // 置无效 (刷新) 请求
    input  logic                        inv_en,
    input  logic                        inv_all,
    input  logic                        inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]    inv_sel_pa,

    // 本条目内容透传输出
    output SDTLB_TAG_ITEM_t             tag_item,
    output logic                        tag_valid
);

    wire cam0_req_match;
    wire cam1_req_match;
    wire inv_sel_match;

    sdtlb_tag_item_match u_cam0_match (
        .tag_pa_base (tag_item.pa_base),
        .tag_pa_up   (tag_item.pa_up),
        .pa          (cam0_req_pa[PA_WIDTH-1:PA_BASE_LSB]),
        .match       (cam0_req_match)
    );

    sdtlb_tag_item_match u_cam1_match (
        .tag_pa_base (tag_item.pa_base),
        .tag_pa_up   (tag_item.pa_up),
        .pa          (cam1_req_pa[PA_WIDTH-1:PA_BASE_LSB]),
        .match       (cam1_req_match)
    );

    sdtlb_tag_item_match u_inv_match (
        .tag_pa_base (tag_item.pa_base),
        .tag_pa_up   (tag_item.pa_up),
        .pa          (inv_sel_pa),
        .match       (inv_sel_match)
    );

    // 同拍 inv + fill: 置无效优先, 本次装填丢弃.
    // note: inv 分支刻意不带 tag_valid, 否则条目当前 !valid 时 inv 分支不会被选中
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tag_valid <= 1'b0;
        end
        else if (inv_en & (inv_all | (inv_sel & inv_sel_match))) begin
            tag_valid <= 1'b0;
        end
        else if (fill_en) begin
            tag_valid <= 1'b1;
        end
    end

    always_latch begin
        if (fill_en_icg) begin
            tag_item.pa_base <= fill_pa_base;
            tag_item.pa_up   <= fill_pa_up;
        end
    end

    assign cam0_hit = cam0_req_en && tag_valid && cam0_req_match;
    assign cam1_hit = cam1_req_en && tag_valid && cam1_req_match;

`ifdef ASSERT_ON
    // 装填的时候, fill_pa_up 必须大于等于 fill_pa_base (否则就是非法的装填请求)
    `assert_clk(a_fill_pa_range_valid, ((fill_en == 1'b0) || (fill_pa_up >= fill_pa_base[PA_UP_WIDTH-1:0])))

    // 装填有效当拍 (T+1, 给 icg 布防) 和下一拍 (T+2, 正式写 Latch) 都不允许查表:
    // 前者是为了不在写窗口打开时命中一个还在装的条目, 后者是 Latch 正在被写、比较结果不可信.
    // sdtlb 顶层还有一条覆盖 T+0 / T+1 / T+2 三拍的断言 (a_camN_req_fill_exclusive), 这里是条目自己那部分
    `assert_clk(a_fill_cam_exclusive,      (fill_en |->  !(cam0_req_en || cam1_req_en)))
    `assert_clk(a_fill_next_cam_exclusive, (fill_en |=> !(cam0_req_en || cam1_req_en)))

    wire inv_match_for_assert = tag_valid & inv_en & inv_sel & inv_sel_match;
`endif

endmodule

`default_nettype wire
