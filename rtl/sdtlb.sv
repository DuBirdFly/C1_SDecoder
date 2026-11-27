`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdtlb
import sdecoder_pkg::*;
(
    input  logic                                clk,
    input  logic                                rst_n,

    input  logic                                cam0_req_en,
    input  logic [PA_WIDTH-1:0]                 cam0_req_pa,
    input  logic [REQ_ID_WIDTH-1:0]             cam0_req_id,

    output logic                                cam0_hit,
    output SDTLB_TAG_ITEM_t                     cam0_hit_tag_item,
    output SDTLB_DATA_ITEM_t                    cam0_hit_data_item,
    output logic [REQ_ID_WIDTH-1:0]             cam0_hit_id,

    output logic                                cam0_miss_en,
    output logic [PA_WIDTH-1:0]                 cam0_miss_pa,
    output logic [REQ_ID_WIDTH-1:0]             cam0_miss_id,

    input  logic                                cam1_req_en,
    input  logic [PA_WIDTH-1:0]                 cam1_req_pa,
    input  logic [REQ_ID_WIDTH-1:0]             cam1_req_id,

    output logic                                cam1_hit,
    output SDTLB_TAG_ITEM_t                     cam1_hit_tag_item,
    output SDTLB_DATA_ITEM_t                    cam1_hit_data_item,
    output logic [REQ_ID_WIDTH-1:0]             cam1_hit_id,

    output logic                                cam1_miss_en,
    output logic [PA_WIDTH-1:0]                 cam1_miss_pa,
    output logic [REQ_ID_WIDTH-1:0]             cam1_miss_id,

    input  logic                                fill_en,
    input  logic [PA_BASE_WIDTH-1:0]            fill_pa_base,
    input  logic [PA_UP_WIDTH-1:0]              fill_pa_up,
    input  logic [EID_WIDTH-1:0]                fill_eid,
    input  logic [TOKEN_ID_WIDTH-1:0]           fill_token_id,
    input  logic [TOKEN_VALUE_WIDTH-1:0]        fill_token_value,
    input  logic [S_PFN_WIDTH-1:0]              fill_s_pfn,

    input  logic                                inv_en,
    input  logic                                inv_all,
    input  logic                                inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]            inv_sel_pa
);

    SDTLB_TAG_ITEM_t              tag_item  [SDTLB_ENTRIES];
    SDTLB_DATA_ITEM_t             data_item [SDTLB_ENTRIES];

    logic [SDTLB_ENTRIES-1:0]     cam0_hit_vector;
    logic                         cam0_hit_st0;
    logic [SDTLB_ENTRIES-1:0]     cam0_hit_vector_st1;
    logic                         cam0_hit_st1;
    logic                         cam0_req_en_st1;
    logic [PA_WIDTH-1:0]          cam0_req_pa_st1;
    logic [REQ_ID_WIDTH-1:0]      cam0_req_id_st1;
    SDTLB_TAG_ITEM_t              cam0_hit_tag_sel_st1;
    logic [SDTLB_ENTRIES-1:0]     cam0_hit_vector_st2;
    logic                         cam0_hit_st2;
    logic                         cam0_req_en_st2;
    logic [PA_WIDTH-1:0]          cam0_req_pa_st2;
    logic [REQ_ID_WIDTH-1:0]      cam0_req_id_st2;
    SDTLB_TAG_ITEM_t              cam0_hit_tag_st2;
    SDTLB_DATA_ITEM_t             cam0_hit_data_sel_st2;
    logic                         cam0_hit_st3;
    logic                         cam0_req_en_st3;
    logic [PA_WIDTH-1:0]          cam0_req_pa_st3;
    logic [REQ_ID_WIDTH-1:0]      cam0_req_id_st3;
    SDTLB_TAG_ITEM_t              cam0_hit_tag_st3;
    SDTLB_DATA_ITEM_t             cam0_hit_data_st3;

    // cam1
    logic [SDTLB_ENTRIES-1:0]     cam1_hit_vector;
    logic                         cam1_hit_st0;
    logic [SDTLB_ENTRIES-1:0]     cam1_hit_vector_st1;
    logic                         cam1_hit_st1;
    logic                         cam1_req_en_st1;
    logic [PA_WIDTH-1:0]          cam1_req_pa_st1;
    logic [REQ_ID_WIDTH-1:0]      cam1_req_id_st1;
    SDTLB_TAG_ITEM_t              cam1_hit_tag_sel_st1;
    logic [SDTLB_ENTRIES-1:0]     cam1_hit_vector_st2;
    logic                         cam1_hit_st2;
    logic                         cam1_req_en_st2;
    logic [PA_WIDTH-1:0]          cam1_req_pa_st2;
    logic [REQ_ID_WIDTH-1:0]      cam1_req_id_st2;
    SDTLB_TAG_ITEM_t              cam1_hit_tag_st2;
    SDTLB_DATA_ITEM_t             cam1_hit_data_sel_st2;
    logic                         cam1_hit_st3;
    logic                         cam1_req_en_st3;
    logic [PA_WIDTH-1:0]          cam1_req_pa_st3;
    logic [REQ_ID_WIDTH-1:0]      cam1_req_id_st3;
    SDTLB_TAG_ITEM_t              cam1_hit_tag_st3;
    SDTLB_DATA_ITEM_t             cam1_hit_data_st3;

    logic [SDTLB_ENTRIES-1:0]     tag_valid_vector;
    logic [SDTLB_ENTRIES-1:0]     occupy_vector;

    logic [SDTLB_ENTRIES-1:0]     fill_en_vector_st0;

    logic [SDTLB_ENTRIES-1:0]     fill_en_vector_st1;
    logic [PA_BASE_WIDTH-1:0]     fill_pa_base_st1;
    logic [PA_UP_WIDTH-1:0]       fill_pa_up_st1;
    logic [EID_WIDTH-1:0]         fill_eid_st1;
    logic [TOKEN_ID_WIDTH-1:0]    fill_token_id_st1;
    logic [TOKEN_VALUE_WIDTH-1:0] fill_token_value_st1;
    logic [S_PFN_WIDTH-1:0]       fill_s_pfn_st1;

    logic [SDTLB_ENTRIES-1:0]     fill_en_vector_st2;
    logic [EID_WIDTH-1:0]         fill_eid_st2;
    logic [TOKEN_ID_WIDTH-1:0]    fill_token_id_st2;
    logic [TOKEN_VALUE_WIDTH-1:0] fill_token_value_st2;
    logic [S_PFN_WIDTH-1:0]       fill_s_pfn_st2;

    assign occupy_vector = tag_valid_vector | fill_en_vector_st1;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_en_vector_st1   <= '0;
            fill_pa_base_st1     <= '0;
            fill_pa_up_st1       <= '0;
            fill_eid_st1         <= '0;
            fill_token_id_st1    <= '0;
            fill_token_value_st1 <= '0;
            fill_s_pfn_st1       <= '0;

            fill_en_vector_st2   <= '0;
            fill_eid_st2         <= '0;
            fill_token_id_st2    <= '0;
            fill_token_value_st2 <= '0;
            fill_s_pfn_st2       <= '0;
        end
        else begin
            fill_en_vector_st1   <= fill_en_vector_st0;
            fill_pa_base_st1     <= fill_pa_base;
            fill_pa_up_st1       <= fill_pa_up;
            fill_eid_st1         <= fill_eid;
            fill_token_id_st1    <= fill_token_id;
            fill_token_value_st1 <= fill_token_value;
            fill_s_pfn_st1       <= fill_s_pfn;

            fill_en_vector_st2   <= fill_en_vector_st1;
            fill_eid_st2         <= fill_eid_st1;
            fill_token_id_st2    <= fill_token_id_st1;
            fill_token_value_st2 <= fill_token_value_st1;
            fill_s_pfn_st2       <= fill_s_pfn_st1;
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
        .fill_en_vector     (fill_en_vector_st0 )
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

        .fill_en_vector     (fill_en_vector_st1  ),
        .fill_pa_base       (fill_pa_base_st1    ),
        .fill_pa_up         (fill_pa_up_st1      ),

        .inv_en             (inv_en             ),
        .inv_all            (inv_all            ),
        .inv_sel            (inv_sel            ),
        .inv_sel_pa         (inv_sel_pa         ),

        .tag_item           (tag_item           ),
        .tag_valid_vector   (tag_valid_vector   )
    );

    sdtlb_data u_sdtlb_data (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .fill_en_vector     (fill_en_vector_st2  ),   // T+2 进 icg -> T+3 开窗
        .fill_eid           (fill_eid_st2        ),   // 数组内部再打一拍, T+3 有效
        .fill_token_id      (fill_token_id_st2   ),
        .fill_token_value   (fill_token_value_st2),
        .fill_s_pfn         (fill_s_pfn_st2      ),

        .data_item          (data_item          )
    );

    // ---- 查表流水 (见 wavedrom sdtlb_cam_req) ----
    // st0: 组合比较得到命中向量与 hit
    assign cam0_hit_st0 = |cam0_hit_vector;
    assign cam1_hit_st0 = |cam1_hit_vector;

    // st1: 用打拍后的命中向量选 Tag
    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_TAG_ITEM_WIDTH)
    ) u_onehot0_mux_tag0 (
        .sel    (cam0_hit_vector_st1),
        .din    (tag_item),
        .dout   (cam0_hit_tag_sel_st1)
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_TAG_ITEM_WIDTH)
    ) u_onehot0_mux_tag1 (
        .sel    (cam1_hit_vector_st1),
        .din    (tag_item),
        .dout   (cam1_hit_tag_sel_st1)
    );

    // st2: 用再打一拍后的命中向量选 DATA
    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_DATA_ITEM_WIDTH)
    ) u_onehot0_mux_data0 (
        .sel    (cam0_hit_vector_st2),
        .din    (data_item),
        .dout   (cam0_hit_data_sel_st2)
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_DATA_ITEM_WIDTH)
    ) u_onehot0_mux_data1 (
        .sel    (cam1_hit_vector_st2),
        .din    (data_item),
        .dout   (cam1_hit_data_sel_st2)
    );

    assign cam0_hit_st2 = |cam0_hit_vector_st2;
    assign cam1_hit_st2 = |cam1_hit_vector_st2;

    assign cam0_miss_en = cam0_req_en_st1 && !cam0_hit_st1;
    assign cam0_miss_pa = cam0_req_pa_st1;
    assign cam0_miss_id = cam0_req_id_st1;
    assign cam1_miss_en = cam1_req_en_st1 && !cam1_hit_st1;
    assign cam1_miss_pa = cam1_req_pa_st1;
    assign cam1_miss_id = cam1_req_id_st1;

    // 流水寄存器: st0 -> st1 -> st2 -> st3
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cam0_hit_vector_st1 <= '0;
            cam0_hit_st1        <= 1'b0;
            cam0_req_en_st1     <= 1'b0;
            cam0_req_pa_st1     <= '0;
            cam0_req_id_st1     <= '0;
            cam0_req_en_st2     <= 1'b0;
            cam0_req_pa_st2     <= '0;
            cam0_req_id_st2     <= '0;
            cam0_req_en_st3     <= 1'b0;
            cam0_req_pa_st3     <= '0;
            cam0_req_id_st3     <= '0;
            cam0_hit_vector_st2 <= '0;
            cam0_hit_tag_st2    <= '0;
            cam0_hit_st3        <= 1'b0;
            cam0_hit_tag_st3    <= '0;
            cam0_hit_data_st3   <= '0;

            cam1_hit_vector_st1 <= '0;
            cam1_hit_st1        <= 1'b0;
            cam1_req_en_st1     <= 1'b0;
            cam1_req_pa_st1     <= '0;
            cam1_req_id_st1     <= '0;
            cam1_req_en_st2     <= 1'b0;
            cam1_req_pa_st2     <= '0;
            cam1_req_id_st2     <= '0;
            cam1_req_en_st3     <= 1'b0;
            cam1_req_pa_st3     <= '0;
            cam1_req_id_st3     <= '0;
            cam1_hit_vector_st2 <= '0;
            cam1_hit_tag_st2    <= '0;
            cam1_hit_st3        <= 1'b0;
            cam1_hit_tag_st3    <= '0;
            cam1_hit_data_st3   <= '0;
        end
        else begin
            // st0 -> st1
            cam0_hit_vector_st1 <= cam0_hit_vector;
            cam0_hit_st1        <= cam0_hit_st0;
            cam0_req_en_st1     <= cam0_req_en;
            cam0_req_pa_st1     <= cam0_req_pa;
            cam0_req_id_st1     <= cam0_req_id;

            cam1_hit_vector_st1 <= cam1_hit_vector;
            cam1_hit_st1        <= cam1_hit_st0;
            cam1_req_en_st1     <= cam1_req_en;
            cam1_req_pa_st1     <= cam1_req_pa;
            cam1_req_id_st1     <= cam1_req_id;

            cam0_hit_vector_st2 <= cam0_hit_vector_st1;
            cam0_hit_tag_st2    <= cam0_hit_tag_sel_st1;
            cam0_req_en_st2     <= cam0_req_en_st1;
            cam0_req_pa_st2     <= cam0_req_pa_st1;
            cam0_req_id_st2     <= cam0_req_id_st1;
            cam1_hit_vector_st2 <= cam1_hit_vector_st1;
            cam1_hit_tag_st2    <= cam1_hit_tag_sel_st1;
            cam1_req_en_st2     <= cam1_req_en_st1;
            cam1_req_pa_st2     <= cam1_req_pa_st1;
            cam1_req_id_st2     <= cam1_req_id_st1;

            cam0_hit_st3        <= cam0_hit_st2;
            cam0_req_en_st3     <= cam0_req_en_st2;
            cam0_req_pa_st3     <= cam0_req_pa_st2;
            cam0_req_id_st3     <= cam0_req_id_st2;
            cam0_hit_tag_st3    <= cam0_hit_tag_st2;
            cam0_hit_data_st3   <= cam0_hit_data_sel_st2;
            cam1_hit_st3        <= cam1_hit_st2;
            cam1_req_en_st3     <= cam1_req_en_st2;
            cam1_req_pa_st3     <= cam1_req_pa_st2;
            cam1_req_id_st3     <= cam1_req_id_st2;
            cam1_hit_tag_st3    <= cam1_hit_tag_st2;
            cam1_hit_data_st3   <= cam1_hit_data_sel_st2;
        end
    end

    assign cam0_hit           = cam0_hit_st3;
    assign cam0_hit_tag_item  = cam0_hit_tag_st3;
    assign cam0_hit_data_item = cam0_hit_data_st3;
    assign cam0_hit_id        = cam0_req_id_st3;
    assign cam1_hit           = cam1_hit_st3;
    assign cam1_hit_tag_item  = cam1_hit_tag_st3;
    assign cam1_hit_data_item = cam1_hit_data_st3;
    assign cam1_hit_id        = cam1_req_id_st3;

`ifdef ASSERT_ON
    // 装填目标必须严格 one-hot (否则这次装填会漏填 / 多填条目)
    `assert_clk(a_fill_onehot0, (fill_en |-> $onehot(fill_en_vector_st0)))

    // 两个阵列在 icg 之前收到的整拍使能同样必须严格 one-hot (组合那一份由上面的 a_fill_onehot0 管)
    `assert_clk(a_fill_tag_en_onehot0,  ((|fill_en_vector_st1) |-> $onehot(fill_en_vector_st1)))
    `assert_clk(a_fill_data_en_onehot0, ((|fill_en_vector_st2) |-> $onehot(fill_en_vector_st2)))

    // 外界约定: 写 TAG 的窗口所在的那一整拍 (T+2, 即 |fill_en_vector_st2 为 1 的拍) 不能查表.
    // 那拍 tag 正在被改, CAM 组合比较的结果不可信; 条目层也有同一件事的断言 (a_fill_next_cam_exclusive)
    `assert_clk(a_cam0_req_fill_exclusive, (!(cam0_req_en && (|fill_en_vector_st2))))
    `assert_clk(a_cam1_req_fill_exclusive, (!(cam1_req_en && (|fill_en_vector_st2))))

    // [TODO] 5.3.1 (写 TAG 窗口那拍有 inv 就丢这次装填) 的哨兵先关掉: 现在 icg 的 E 上
    //        还没串 ~inv_any, 直接开会每拍报. 等把 "inv_en & (inv_all | inv_sel)" 门控加到
    //        阵列的 icg 输入之后, 再把这条打开
    // `assert_clk(a_fill_wr_no_inv, ((|fill_en_vector_st2) |-> !(inv_en && (inv_all || inv_sel))))

    // 两条有效条目覆盖同一个 PA 时响应数据未定义 (设计方案要求上报 tlb_multi_hit, 暂未实现)
    // 这里先把它当错误抓出来; 实现多命中上报后应改成告警口径
    // 看 st1 打拍后的向量: Tag 和 DATA 的响应都是它选出来的
    `assert_clk(a_cam0_hit_vector_onehot0, $onehot0(cam0_hit_vector_st1))
    `assert_clk(a_cam1_hit_vector_onehot0, $onehot0(cam1_hit_vector_st1))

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
