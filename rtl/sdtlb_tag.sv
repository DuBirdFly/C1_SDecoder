`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdtlb_tag
import sdecoder_pkg::*;
(
    input  logic                                clk,
    input  logic                                rst_n,

    // 查表端口 0 (CAM0): accept 有效时广播给全部条目做比较
    input  logic                                cam0_req_en,
    input  logic [PA_WIDTH-1:0]                 cam0_req_pa,
    output logic [SDTLB_ENTRIES-1:0]            cam0_hit_vector,

    // 查表端口 1 (CAM1)
    input  logic                                cam1_req_en,
    input  logic [PA_WIDTH-1:0]                 cam1_req_pa,
    output logic [SDTLB_ENTRIES-1:0]            cam1_hit_vector,

    // 装填写入: 已经门控好的 one-hot 写使能 (每条一位, 由 tlb_fill_pointer 的出口给出).
    // 它在本拍是整拍有效: 一路直接给条目置 Valid, 一路经 icg 收窄到下一拍的高电平半拍再去写 Latch
    input  logic [SDTLB_ENTRIES-1:0]            fill_en_vector,
    input  logic [PA_BASE_WIDTH-1:0]            fill_pa_base,
    input  logic [PA_UP_WIDTH-1:0]              fill_pa_up,

    // 置无效 (刷新) 请求
    input  logic                                inv_en,
    input  logic                                inv_all,
    input  logic                                inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]            inv_sel_pa,

    output SDTLB_TAG_ITEM_t                     tag_item [SDTLB_ENTRIES],

    // 各条目的有效位: 给装填指针判断 "有没有空闲条目"
    output logic [SDTLB_ENTRIES-1:0]            tag_valid_vector
);

    // icg 的 Q: 比 fill_en_vector 晚一拍, 只在高电平半拍有效
    logic [SDTLB_ENTRIES-1:0] fill_en_vector_icg;

    genvar genvar_i;
    generate
        for (genvar_i = 0; genvar_i < SDTLB_ENTRIES; genvar_i++) begin : gen_tag_item
            // 把使能收窄到高电平半拍再给 Latch, 这样写窗口关断沿离下一笔数据跳变还有半个周期,
            // 背靠背装填也不会把下一笔的数据写进上一条 (见 doc/design_plan/Latch 易错点.md)
            icg u_icg (
                .CP             (clk                             ),
                .E              (fill_en_vector[genvar_i]        ),
                .Q              (fill_en_vector_icg[genvar_i]    )
            );

            sdtlb_tag_item u_tag_item (
                .clk              (clk),
                .rst_n            (rst_n),

                .cam0_req_en      (cam0_req_en),
                .cam0_req_pa      (cam0_req_pa),
                .cam0_hit         (cam0_hit_vector[genvar_i]),

                .cam1_req_en      (cam1_req_en),
                .cam1_req_pa      (cam1_req_pa),
                .cam1_hit         (cam1_hit_vector[genvar_i]),

                .fill_en          (fill_en_vector[genvar_i]),       // 置 Valid (整拍)
                .fill_en_icg      (fill_en_vector_icg[genvar_i]),   // 写 Latch (半拍)
                .fill_pa_base     (fill_pa_base),
                .fill_pa_up       (fill_pa_up),

                .inv_en           (inv_en),
                .inv_all          (inv_all),
                .inv_sel          (inv_sel),
                .inv_sel_pa       (inv_sel_pa),

                .tag_item         (tag_item[genvar_i]),
                .tag_valid        (tag_valid_vector[genvar_i])
            );
        end
    endgenerate

`ifdef ASSERT_ON
    logic [SDTLB_ENTRIES-1:0] inv_match_vector;

    for (genvar_i = 0; genvar_i < SDTLB_ENTRIES; genvar_i++) begin : gen_inv_match
        assign inv_match_vector[genvar_i] = gen_tag_item[genvar_i].u_tag_item.inv_match_for_assert;
    end

    // inv_sel 相当于一次 CAM 查表: 装填不与已有条目冲突的前提下, 它最多命中一个条目
    `assert_clk(a_inv_sel_onehot0, ((inv_en && inv_sel) |-> $onehot0(inv_match_vector)))
`endif

endmodule

`default_nettype wire
