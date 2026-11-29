`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

module sdtlb
import sdecoder_pkg::*;
(
    // =====================================================================
    // Clock & Reset
    input  logic                                clk,
    input  logic                                rst_n,

    // =====================================================================
    // CAM[0] 查表接口
    input  logic                                cam0_req_valid,
    output logic                                cam0_req_ready,
    input  SDTLB_REQ_ITEM_t                     cam0_req_item,

    output logic                                cam0_hit_en,
    output SDTLB_HIT_ITEM_t                     cam0_hit_item,

    output logic                                cam0_miss_en,
    output SDTLB_REQ_ITEM_t                     cam0_miss_item,

    // =====================================================================
    // CAM[1] 查表接口
    input  logic                                cam1_req_valid,
    output logic                                cam1_req_ready,
    input  SDTLB_REQ_ITEM_t                     cam1_req_item,

    output logic                                cam1_hit_en,
    output SDTLB_HIT_ITEM_t                     cam1_hit_item,

    output logic                                cam1_miss_en,
    output SDTLB_REQ_ITEM_t                     cam1_miss_item,

    // =====================================================================
    // 装填接口
    input  logic                                fill_valid,
    output logic                                fill_ready,
    input  SDTLB_FILL_ITEM_t                    fill_item,

    // =====================================================================
    // 置无效 (刷新) 接口
    input  logic                                inv_valid,
    output logic                                inv_ready,
    input  logic                                inv_all,
    input  logic                                inv_sel,
    input  logic [PA_BASE_WIDTH-1:0]            inv_sel_pa
);

    // fill_busy 时, 可以继续 fill, 但不能进行 cam
    localparam logic [1:0] FILL_BUSY_CNT_MAX = 2'd3;
    localparam int         FILL_BUSY_CNT_WIDTH = $clog2(FILL_BUSY_CNT_MAX + 1);

    // inv_busy 时, 不影响 fill 和 cam, 但不接受下一笔 inv
    localparam logic [1:0] INV_BUSY_CNT_MAX = 2'd2;
    localparam int         INV_BUSY_CNT_WIDTH = $clog2(INV_BUSY_CNT_MAX + 1);

    // TLB 状态
    logic [SDTLB_ENTRIES-1:0]     tag_valid_vector;
    SDTLB_TAG_ITEM_t              tag_item  [SDTLB_ENTRIES];
    SDTLB_DATA_ITEM_t             data_item [SDTLB_ENTRIES];

    // 查表握手
    logic                         cam0_req_en;
    logic                         cam1_req_en;

    // 装填相关
    logic                         fill_en;
    logic [SDTLB_ENTRIES-1:0]     fill_en_vector_st0;       // comb
    logic [SDTLB_ENTRIES-1:0]     fill_en_vector_st1;       // ff
    logic [SDTLB_ENTRIES-1:0]     fill_en_vector_st2;       // ff

    SDTLB_FILL_ITEM_t             fill_item_st1;            // ff
    SDTLB_FILL_ITEM_t             fill_item_st2;            // ff

    logic [FILL_BUSY_CNT_WIDTH-1:0] fill_busy_cnt;
    logic                           fill_busy;

    // 查表 (ST0)
    logic [SDTLB_ENTRIES-1:0]     cam0_hit_vector_st0;                      // comb
    wire                          cam0_hit_en_st0 = |cam0_hit_vector_st0;   // comb

    logic [SDTLB_ENTRIES-1:0]     cam1_hit_vector_st0;                      // comb
    wire                          cam1_hit_en_st0 = |cam1_hit_vector_st0;   // comb

    // 查表 (ST1)
    logic                         cam0_req_en_st1;          // ff
    SDTLB_REQ_ITEM_t              cam0_req_item_st1;        // ff
    logic                         cam0_hit_en_st1;          // ff
    logic [SDTLB_ENTRIES-1:0]     cam0_hit_vector_st1;      // ff
    SDTLB_TAG_ITEM_t              cam0_hit_tag_item_st1;    // comb

    logic                         cam1_req_en_st1;          // ff
    SDTLB_REQ_ITEM_t              cam1_req_item_st1;        // ff
    logic                         cam1_hit_en_st1;          // ff
    logic [SDTLB_ENTRIES-1:0]     cam1_hit_vector_st1;      // ff
    SDTLB_TAG_ITEM_t              cam1_hit_tag_item_st1;    // comb

    // 查表 (ST2)
    logic                         cam0_req_en_st2;          // ff
    SDTLB_REQ_ITEM_t              cam0_req_item_st2;        // ff
    logic                         cam0_hit_en_st2;          // ff
    logic [SDTLB_ENTRIES-1:0]     cam0_hit_vector_st2;      // ff
    SDTLB_TAG_ITEM_t              cam0_hit_tag_item_st2;    // ff
    SDTLB_DATA_ITEM_t             cam0_hit_data_item_st2;   // comb

    logic                         cam1_req_en_st2;          // ff
    SDTLB_REQ_ITEM_t              cam1_req_item_st2;        // ff
    logic                         cam1_hit_en_st2;          // ff
    logic [SDTLB_ENTRIES-1:0]     cam1_hit_vector_st2;      // ff
    SDTLB_TAG_ITEM_t              cam1_hit_tag_item_st2;    // ff
    SDTLB_DATA_ITEM_t             cam1_hit_data_item_st2;   // comb

    // 查表 (ST3)
    logic                         cam0_req_en_st3;          // ff
    SDTLB_REQ_ITEM_t              cam0_req_item_st3;        // ff
    logic                         cam0_hit_en_st3;          // ff
    SDTLB_TAG_ITEM_t              cam0_hit_tag_item_st3;    // ff
    SDTLB_DATA_ITEM_t             cam0_hit_data_item_st3;   // ff

    logic                         cam1_req_en_st3;          // ff
    SDTLB_REQ_ITEM_t              cam1_req_item_st3;        // ff
    logic                         cam1_hit_en_st3;          // ff
    SDTLB_TAG_ITEM_t              cam1_hit_tag_item_st3;    // ff
    SDTLB_DATA_ITEM_t             cam1_hit_data_item_st3;   // ff

    // 置无效 (刷新) 相关
    logic [INV_BUSY_CNT_WIDTH-1:0] inv_busy_cnt;
    // 握手当拍把参数锁下来: 请求方握完手就能撤, 真正的生效在 inv_done 那拍
    logic                         inv_all_r;
    logic                         inv_sel_r;
    logic [PA_BASE_WIDTH-1:0]     inv_sel_pa_r;
    logic                         inv_start;
    logic                         inv_busy;
    logic                         inv_done;

    // 查表握手: 装填在途 (T+0 / T+1 / T+2) 那三拍拉低 ready, 其余拍都可以收
    assign cam0_req_ready = ~fill_busy;
    assign cam1_req_ready = ~fill_busy;
    assign cam0_req_en    = cam0_req_valid & cam0_req_ready;
    assign cam1_req_en    = cam1_req_valid & cam1_req_ready;

    // 查表输出 (MISS)
    assign cam0_miss_en   = cam0_req_en_st1 & !cam0_hit_en_st1;
    assign cam0_miss_item = cam0_req_item_st1;

    assign cam1_miss_en   = cam1_req_en_st1 & !cam1_hit_en_st1;
    assign cam1_miss_item = cam1_req_item_st1;

    // 查表输出 (HIT)
    assign cam0_hit_en    = cam0_hit_en_st3;
    assign cam0_hit_item  = '{
        req_item:  cam0_req_item_st3,
        tag_item:  cam0_hit_tag_item_st3,
        data_item: cam0_hit_data_item_st3
    };

    assign cam1_hit_en    = cam1_hit_en_st3;
    assign cam1_hit_item  = '{
        req_item:  cam1_req_item_st3,
        tag_item:  cam1_hit_tag_item_st3,
        data_item: cam1_hit_data_item_st3
    };

    // 寄存器打拍 (FILL 装填通路)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_en_vector_st1   <= '0;
            fill_en_vector_st2   <= '0;
        end
        else begin
            fill_en_vector_st1   <= fill_en_vector_st0;
            fill_en_vector_st2   <= fill_en_vector_st1;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_busy_cnt <= '0;
        end
        else if (fill_en) begin
            fill_busy_cnt <= 1'b1;
        end
        else if (fill_busy_cnt == FILL_BUSY_CNT_MAX) begin
            fill_busy_cnt <= '0;
        end
        else if (fill_busy_cnt != '0) begin
            fill_busy_cnt <= fill_busy_cnt + 1'b1;
        end
    end

    assign fill_busy     = fill_en | (fill_busy_cnt != '0);

    always_ff @(posedge clk) begin
        fill_item_st1 <= fill_item;
        fill_item_st2 <= fill_item_st1;
    end

    // 寄存器打拍 (CAM 查表通路)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cam0_req_en_st1         <= 1'b0;
            cam0_req_en_st2         <= 1'b0;
            cam0_req_en_st3         <= 1'b0;

            cam0_hit_en_st1         <= 1'b0;
            cam0_hit_en_st2         <= 1'b0;
            cam0_hit_en_st3         <= 1'b0;

            cam0_hit_vector_st1     <= '0;
            cam0_hit_vector_st2     <= '0;

            cam1_req_en_st1         <= 1'b0;
            cam1_req_en_st2         <= 1'b0;
            cam1_req_en_st3         <= 1'b0;

            cam1_hit_en_st1         <= 1'b0;
            cam1_hit_en_st2         <= 1'b0;
            cam1_hit_en_st3         <= 1'b0;

            cam1_hit_vector_st1     <= '0;
            cam1_hit_vector_st2     <= '0;
        end
        else begin
            cam0_req_en_st1         <= cam0_req_en;
            cam0_req_en_st2         <= cam0_req_en_st1;
            cam0_req_en_st3         <= cam0_req_en_st2;

            cam0_hit_en_st1         <= cam0_hit_en_st0;
            cam0_hit_en_st2         <= cam0_hit_en_st1;
            cam0_hit_en_st3         <= cam0_hit_en_st2;

            cam0_hit_vector_st1     <= cam0_hit_vector_st0;
            cam0_hit_vector_st2     <= cam0_hit_vector_st1;

            cam1_req_en_st1         <= cam1_req_en;
            cam1_req_en_st2         <= cam1_req_en_st1;
            cam1_req_en_st3         <= cam1_req_en_st2;

            cam1_hit_en_st1         <= cam1_hit_en_st0;
            cam1_hit_en_st2         <= cam1_hit_en_st1;
            cam1_hit_en_st3         <= cam1_hit_en_st2;

            cam1_hit_vector_st1     <= cam1_hit_vector_st0;
            cam1_hit_vector_st2     <= cam1_hit_vector_st1;
        end
    end

    always_ff @(posedge clk) begin
        cam0_req_item_st1           <= cam0_req_item;
        cam0_req_item_st2           <= cam0_req_item_st1;
        cam0_req_item_st3           <= cam0_req_item_st2;

        cam0_hit_tag_item_st2       <= cam0_hit_tag_item_st1;
        cam0_hit_tag_item_st3       <= cam0_hit_tag_item_st2;

        cam0_hit_data_item_st3      <= cam0_hit_data_item_st2;

        cam1_req_item_st1           <= cam1_req_item;
        cam1_req_item_st2           <= cam1_req_item_st1;
        cam1_req_item_st3           <= cam1_req_item_st2;

        cam1_hit_tag_item_st2       <= cam1_hit_tag_item_st1;
        cam1_hit_tag_item_st3       <= cam1_hit_tag_item_st2;
        cam1_hit_data_item_st3      <= cam1_hit_data_item_st2;
    end


    // 置无效 (刷新): 方案 2 "持续多拍" —— SDIOR 拉住 inv_valid 直到 SDTLB 给 inv_ready.
    //   1. 空闲就接受 (inv_start), 不用等装填: 置无效要到接受后第 3 拍 (inv_done) 才生效,
    //      那时"接受当拍及之前"发起的装填都已经写完 (valid 在 T+2 的沿置起, TAG 在 T+2 写,
    //      DATA 在 T+3 写), 所以生效顺序天然是 "装填先落、置无效后清", 不会把失效的映射写回去
    //   2. 握手当拍 + 之后 2 拍都算占用 (inv_busy), 期间 (fill_ready = ~inv_busy) 不收新装填 ——
    //      这条是关键: 若允许在 inv_done 那拍再发起装填, 它的 valid 会在置无效清完之后才置起,
    //      失效就被 "复活" 了
    //   3. 最后 1 拍 (inv_done) 才真正对匹配条目拉低 tag_valid
    assign inv_ready = (inv_busy_cnt == '0);
    assign inv_start = inv_valid & inv_ready;
    assign inv_busy  = inv_start | (inv_busy_cnt != '0);   // 握手当拍也算占用, 一共 3 拍
    assign inv_done  = (inv_busy_cnt == INV_BUSY_CNT_MAX);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            inv_all_r    <= 1'b0;
            inv_sel_r    <= 1'b0;
            inv_sel_pa_r <= '0;
        end
        else if (inv_start) begin
            inv_all_r    <= inv_all;
            inv_sel_r    <= inv_sel;
            inv_sel_pa_r <= inv_sel_pa;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            inv_busy_cnt <= '0;
        end
        else if (inv_start) begin
            inv_busy_cnt <= 1'b1;
        end
        else if (inv_busy) begin
            inv_busy_cnt <= inv_done ? '0 : (inv_busy_cnt + 1'b1);
        end
    end

    // 装填握手: 置无效占用的 3 拍 (inv_busy) 里不收新装填, 其余拍都可以收 (支持背靠背);
    // 置无效"接受"那一拍本身允许再收一笔装填, 两者各走各的
    assign fill_ready = ~inv_busy;
    assign fill_en = fill_valid & fill_ready;

    tlb_fill_pointer #(
        .TLB_ENTRY_NUMBER   (SDTLB_ENTRIES      )
    ) u_tlb_fill_pointer (
        .clk                (clk                ),
        .rst_n              (rst_n              ),
        .occupy_vector      (tag_valid_vector | fill_en_vector_st1  ),
        .fill_en            (fill_en          ),   // 握手成功那拍才真正选目标 / 发起装填
        .fill_en_vector     (fill_en_vector_st0 )
    );

    sdtlb_tag u_sdtlb_tag (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .cam0_req_en        (cam0_req_en        ),
        .cam0_req_pa        (cam0_req_item.pa   ),
        .cam0_hit_vector    (cam0_hit_vector_st0),

        .cam1_req_en        (cam1_req_en        ),
        .cam1_req_pa        (cam1_req_item.pa   ),
        .cam1_hit_vector    (cam1_hit_vector_st0),

        .fill_en_vector     (fill_en_vector_st1                 ),
        .fill_pa_base       (fill_item_st1.tag_item.pa_base     ),
        .fill_pa_up         (fill_item_st1.tag_item.pa_up       ),

        .inv_en             (inv_done           ),
        .inv_all            (inv_all_r          ),
        .inv_sel            (inv_sel_r          ),
        .inv_sel_pa         (inv_sel_pa_r       ),

        .tag_item           (tag_item           ),
        .tag_valid_vector   (tag_valid_vector   )
    );

    sdtlb_data u_sdtlb_data (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .fill_en_vector     (fill_en_vector_st2                 ),
        .fill_eid           (fill_item_st2.data_item.eid        ),
        .fill_token_id      (fill_item_st2.data_item.token_id   ),
        .fill_token_value   (fill_item_st2.data_item.token_value),
        .fill_s_pfn         (fill_item_st2.data_item.s_pfn      ),

        .data_item          (data_item          )
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_TAG_ITEM_WIDTH)
    ) u_onehot0_mux_tag0 (
        .sel    (cam0_hit_vector_st1),
        .din    (tag_item),
        .dout   (cam0_hit_tag_item_st1)
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_TAG_ITEM_WIDTH)
    ) u_onehot0_mux_tag1 (
        .sel    (cam1_hit_vector_st1),
        .din    (tag_item),
        .dout   (cam1_hit_tag_item_st1)
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_DATA_ITEM_WIDTH)
    ) u_onehot0_mux_data0 (
        .sel    (cam0_hit_vector_st2),
        .din    (data_item),
        .dout   (cam0_hit_data_item_st2)
    );

    onehot0_mux #(
        .N      (SDTLB_ENTRIES),
        .WIDTH  (SDTLB_DATA_ITEM_WIDTH)
    ) u_onehot0_mux_data1 (
        .sel    (cam1_hit_vector_st2),
        .din    (data_item),
        .dout   (cam1_hit_data_item_st2)
    );

`ifdef ASSERT_ON
    // 装填目标必须严格 one-hot (否则这次装填会漏填 / 多填条目)
    `assert_clk(a_fill_onehot0, (fill_en |-> $onehot(fill_en_vector_st0)))

    // 两个阵列在 icg 之前收到的整拍使能同样必须严格 one-hot (组合那一份由上面的 a_fill_onehot0 管)
    `assert_clk(a_fill_tag_en_onehot0,  ((|fill_en_vector_st1) |-> $onehot(fill_en_vector_st1)))
    `assert_clk(a_fill_data_en_onehot0, ((|fill_en_vector_st2) |-> $onehot(fill_en_vector_st2)))

    // "装填在途那 3 拍不能查表" 由 camN_req_ready 握手挡住 (见上面的 fill_busy),
    // 这里不再重复断言

    // 两条有效条目覆盖同一个 PA 时响应数据未定义 (设计方案要求上报 tlb_multi_hit, 暂未实现)
    // 这里先把它当错误抓出来; 实现多命中上报后应改成告警口径
    // 看 st1 打拍后的向量: Tag 和 DATA 的响应都是它选出来的
    `assert_clk(a_cam0_hit_vector_onehot0, $onehot0(cam0_hit_vector_st1))
    `assert_clk(a_cam1_hit_vector_onehot0, $onehot0(cam1_hit_vector_st1))

    // SDecoder 只处理 Mem 空间 (PA[47] = 1 是 IO 空间): 查表 / 装填 / 置无效地址的 PA[47] 都必须为 0.
    // 口径: camN_req_item.pa 是整条 PA[47:0] (bit[PA_WIDTH-1] 就是 PA[47]),
    //       fill_item.tag_item.pa_base 是 PA[47:30] (bit[PA_BASE_WIDTH-1] 才是 PA[47])
    `assert_clk(a_cam0_pa47_zero, (cam0_req_valid |-> !cam0_req_item.pa[PA_WIDTH-1]))
    `assert_clk(a_cam1_pa47_zero, (cam1_req_valid |-> !cam1_req_item.pa[PA_WIDTH-1]))
    `assert_clk(a_fill_pa47_zero, (fill_en |-> !fill_item.tag_item.pa_base[PA_BASE_WIDTH-1]))
    `assert_clk(a_inv_sel_pa47_zero,  ((inv_start && inv_sel) |-> !inv_sel_pa[PA_BASE_WIDTH-1]))

    // 同一次软件刷新只允许一种方式: 握手当拍 inv_all 与 inv_sel 不能同时为 1
    `assert_clk(a_inv_exclusive, (inv_start |-> !(inv_all && inv_sel)))
`endif

endmodule

`default_nettype wire
