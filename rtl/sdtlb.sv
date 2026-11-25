`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// SDTLB: 全相联 (CAM + FF + Latch), 2 个查表端口 (CAM0 / CAM1)
//
// 查表时序 (没有 valid/ready 握手, 只有一个 1 拍使能 camN_req_en):
//   请求拍 T 的 camN_req_en 为 1, 用当拍条目的内容做组合比较;
//   命中向量与选出的 tag / data 快照在 T 的上升沿打 1 拍, T+1 拍由
//   camN_hit / camN_hit_tag_item / camN_hit_data_item 给出.
//   camN_hit 同时充当响应的 valid: 使能为 0 的拍按 0 打拍, 所以请求撤掉后
//   下一拍命中自然归 0, 不会漏出上一拍的陈旧结果.
//
// 装填时序 (见设计方案 "装填时序"):
//   1. 请求拍 T: tlb_fill_pointer 按当拍 Valid 位图选出目标, 与 fill_en、装填数据一起寄存;
//   2. T+1 拍: 用寄存后的 one-hot 使能写 Latch / 置 Valid, T+2 拍起才能被查表命中.
//   写阵列那一拍不能有 camN_req_en (Latch 不支持同拍读写, 由上游反压, 内部断言兜底);
//   那一拍若有置无效 (inv_en & (inv_all | inv_sel)), 置无效优先, 本次装填丢弃;
//   请求拍 T 的 inv_sel 若覆盖本装填地址, 本次装填同样作废 (否则会把刚清掉的映射写回去).
//
// 接口约定 (由外界保证):
//   1. 装填请求之间至少隔 1 拍: 写数据在请求拍打入后要保持到写阵列那拍结束, 否则在使能
//      落下的那个沿上数据会变, Latch 会把下一笔的数据写进上一条;
//   2. 装填 / 置无效的使能与写数据都由上游用 FF 给出
//   3. 写使能是 "目标 one-hot" 与 "写拍有效" 合成的**一根**网络 (fill_en_vector), 不要拆成
//      fill_en & fill_vector[i] 两根独立网络: 沿后会混出 "新目标 × 旧使能", 写到别的条目上.
//
// 装填目标 (见设计方案 "装填指针"):
//   1. 有空闲条目时, 优先装填最低位的空闲条目;
//   2. 没有空闲条目时, 用轮转 $onehot 指针 (设计方案里的 "伪随机指针" 早期先用轮转代替).
//   空闲集合 = 当拍 Valid | 本拍正在写阵列的目标 (后者下一拍才置 Valid);
//   选目标那一拍发生的置无效要下一拍才对空闲集合可见.

module sdtlb
import sdecoder_pkg::*;
(
    input  logic                                clk,
    input  logic                                rst_n,

    // req_en 是 1 拍使能, 与 fill_en 不同拍 (外界保证)
    input  logic                                cam0_req_en,
    input  logic [PA_WIDTH-1:0]                 cam0_req_pa,
    output logic                                cam0_hit,
    output SDTLB_TAG_ITEM_t                     cam0_hit_tag_item,
    output SDTLB_DATA_ITEM_t                    cam0_hit_data_item,

    // 查表端口 1 (CAM1)
    input  logic                                cam1_req_en,
    input  logic [PA_WIDTH-1:0]                 cam1_req_pa,
    output logic                                cam1_hit,
    output SDTLB_TAG_ITEM_t                     cam1_hit_tag_item,
    output SDTLB_DATA_ITEM_t                    cam1_hit_data_item,

    // 装填 (valid & ready 握手)
    input  logic                                fill_valid,
    input  logic                                fill_ready,
    input  logic [PA_BASE_WIDTH-1:0]            fill_pa_base,
    input  logic [PA_UP_WIDTH-1:0]              fill_pa_up,
    input  logic [EID_WIDTH-1:0]                fill_eid,
    input  logic [TOKEN_ID_WIDTH-1:0]           fill_token_id,
    input  logic [TOKEN_VALUE_WIDTH-1:0]        fill_token_value,
    input  logic [S_PFN_WIDTH-1:0]              fill_s_pfn,

    // 置无效 (刷新): 只作用于 Tag 侧的有效位; 地址是 PA[47:30]
    // inv_en 是软件刷新的总使能, inv_all / inv_sel 只在它有效的当拍起作用, 且两者不同时为 1
    input  logic                                inv_en,
    input  logic                                inv_all,
    input  logic                                inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]            inv_sel_pa
);

    logic [SDTLB_ENTRIES-1:0]       fill_en_vector;

    logic [SDTLB_ENTRIES-1:0]       fill_en_vector_r1;
    logic [PA_BASE_WIDTH-1:0]       fill_pa_base_r1;
    logic [PA_UP_WIDTH-1:0]         fill_pa_up_r1;
    logic [EID_WIDTH-1:0]           fill_eid_r1;
    logic [TOKEN_ID_WIDTH-1:0]      fill_token_id_r1;
    logic [TOKEN_VALUE_WIDTH-1:0]   fill_token_value_r1;
    logic [S_PFN_WIDTH-1:0]         fill_s_pfn_r1;

    logic [EID_WIDTH-1:0]           fill_eid_r2;
    logic [TOKEN_ID_WIDTH-1:0]      fill_token_id_r2;
    logic [TOKEN_VALUE_WIDTH-1:0]   fill_token_value_r2;
    logic [S_PFN_WIDTH-1:0]         fill_s_pfn_r2;

    logic [SDTLB_ENTRIES-1:0] occupy_vector;

    assign occupy_vector = tag_valid_vector | fill_en_vector_r1;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_en_vector_r1   <= '0;
            fill_pa_base_r1     <= '0;
            fill_pa_up_r1       <= '0;
            fill_eid_r1         <= '0;
            fill_token_id_r1    <= '0;
            fill_token_value_r1 <= '0;
            fill_s_pfn_r1       <= '0;

            fill_eid_r2         <= '0;
            fill_token_id_r2    <= '0;
            fill_token_value_r2 <= '0;
            fill_s_pfn_r2       <= '0;
        end
        else begin
            fill_en_vector_r1   <= fill_en_vector;
            fill_pa_base_r1     <= fill_pa_base;
            fill_pa_up_r1       <= fill_pa_up;
            fill_eid_r1         <= fill_eid;
            fill_token_id_r1    <= fill_token_id;
            fill_token_value_r1 <= fill_token_value;
            fill_s_pfn_r1       <= fill_s_pfn;

            fill_eid_r2         <= fill_eid_r1;
            fill_token_id_r2    <= fill_token_id_r1;
            fill_token_value_r2 <= fill_token_value_r1;
            fill_s_pfn_r2       <= fill_s_pfn_r1;
        end
    end

    // 装填目标指针: 有空闲条目时指向最低位空闲条目, TLB 满时指向轮转指针
    tlb_fill_pointer #(
        .TLB_ENTRY_NUMBER   (SDTLB_ENTRIES      )
    ) u_tlb_fill_pointer (
        .clk                (clk                ),
        .rst_n              (rst_n              ),
        .occupy_vector      (occupy_vector      ),
        .fill_en            (fill_en            ),
        .fill_en_vector     (fill_en_vector     )
    );

    sdtlb_tag u_sdtlb_tag (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .cam0_req_en        (cam0_req_en        ),
        .cam0_req_pa        (cam0_req_pa        ),
        .cam0_hit_vector    (cam0_hit_vector    ),

        .cam1_req_en        (cam1_req_en        ),
        .cam1_req_pa        (cam1_req_pa        ),
        .cam1_hit_vector    (cam1_hit_vector    ),

        .fill_en_vector     (fill_en_vector     ),
        .fill_pa_base       (fill_pa_base_r1    ),
        .fill_pa_up         (fill_pa_up_r1      ),

        .inv_en             (inv_en             ),
        .inv_all            (inv_all            ),
        .inv_sel            (inv_sel            ),
        .inv_sel_pa         (inv_sel_pa         ),

        .tag_item           (tag_item           ),
        .tag_valid_vector   (tag_valid_vector   )
    );

    sdtlb_data u_sdtlb_data (
        .fill_en_vector     (fill_en_vector_r1  ),
        .fill_eid           (fill_eid_r2        ),
        .fill_token_id      (fill_token_id_r2   ),
        .fill_token_value   (fill_token_value_r2),
        .fill_s_pfn         (fill_s_pfn_r2      ),

        .data_item          (data_item          )
    );

    // 命中读出: 请求拍用组合命中向量从旧 tag / data 选出快照, 与命中向量在同一沿寄存
    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_TAG_ITEM_WIDTH)
    ) u_onehot0_mux_tag0 (
        .sel    (cam0_hit_vector),
        .din    (tag_item),
        .dout   (cam0_hit_tag_sel)
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_DATA_ITEM_WIDTH)
    ) u_onehot0_mux_data0 (
        .sel    (cam0_hit_vector),
        .din    (data_item),
        .dout   (cam0_hit_data_sel)
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_TAG_ITEM_WIDTH)
    ) u_onehot0_mux_tag1 (
        .sel    (cam1_hit_vector),
        .din    (tag_item),
        .dout   (cam1_hit_tag_sel)
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_DATA_ITEM_WIDTH)
    ) u_onehot0_mux_data1 (
        .sel    (cam1_hit_vector),
        .din    (data_item),
        .dout   (cam1_hit_data_sel)
    );

`ifdef ASSERT_ON
    // 装填目标必须严格 one-hot (否则这次装填会漏填 / 多填条目)
    `assert_clk(a_fill_onehot0, (fill_en |-> $onehot(fill_en_vector)))

    // 写阵列拍的目标同样必须严格 one-hot
    `assert_clk(a_fill_write_onehot0, (fill_write_en |-> $onehot(fill_vector_q)))

    // 写阵列拍不允许有置无效 (置无效优先, 冲突的装填在入口就丢了)
    `assert_clk(a_fill_wr_no_inv, (fill_write_en |-> !(inv_en && (inv_all || inv_sel))))

    // 装填请求之间至少隔 1 拍: 写阵列拍不能同时又是请求拍, 否则写数据会在写使能落下
    // 的那个沿上变化, Latch 会把新数据写进上一条 (设计方案 "装填时序")
    `assert_clk(a_fill_req_gap, (fill_en |-> !fill_en_d))

    // 外界约定: 写阵列那一拍不能查表 (Latch 不支持同拍读写)
    `assert_clk(a_cam0_req_fill_exclusive, (!(cam0_req_en && fill_write_en)))
    `assert_clk(a_cam1_req_fill_exclusive, (!(cam1_req_en && fill_write_en)))

    // 两条有效条目覆盖同一个 PA 时响应数据未定义 (设计方案要求上报 tlb_multi_hit, 暂未实现)
    // 这里先把它当错误抓出来; 实现多命中上报后应改成告警口径
    `assert_clk(a_cam0_hit_vector_onehot0, $onehot0(cam0_hit_vector_r))
    `assert_clk(a_cam1_hit_vector_onehot0, $onehot0(cam1_hit_vector_r))

    // SDecoder 只处理 Mem 空间 (PA[47] = 1 是 IO 空间): 查表 / 装填 / 置无效地址的 PA[47] 都必须为 0.
    // 口径: camN_req_pa 是整条 PA[47:0] (bit[PA_WIDTH-1] 就是 PA[47]),
    //       fill_pa_base 是 PA[47:30] (bit[PA_BASE_WIDTH-1] 才是 PA[47])
    `assert_clk(a_cam0_pa47_zero, (cam0_req_en |-> !cam0_req_pa[PA_WIDTH-1]))
    `assert_clk(a_cam1_pa47_zero, (cam1_req_en |-> !cam1_req_pa[PA_WIDTH-1]))
    `assert_clk(a_fill_pa47_zero, (fill_en |-> !fill_pa_base[PA_BASE_WIDTH-1]))
    `assert_clk(a_inv_sel_pa47_zero,  ((inv_en && inv_sel) |-> !inv_sel_pa[PA_BASE_WIDTH-1]))

    // 同一次软件刷新只允许一种方式: inv_en 当拍 inv_all 与 inv_sel 不能同时为 1
    `assert_clk(a_inv_exclusive, (inv_en |-> !(inv_all && inv_sel)))
`endif

endmodule

`default_nettype wire
