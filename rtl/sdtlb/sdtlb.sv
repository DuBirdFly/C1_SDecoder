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
    input  logic                                flush_en,
    input  logic                                flush_all,
    input  logic                                flush_sel,
    input  logic [PA_BASE_WIDTH-1:0]            flush_sel_pa
);

    // =====================================================================
    // 参数定义
    // =====================================================================

    // fill_busy 时, 可以继续 fill, 但不能进行 cam 查表
    localparam FILL_BUSY_CNT_MAX = 2;
    localparam FILL_BUSY_CNT_WIDTH = $clog2(FILL_BUSY_CNT_MAX + 1);

    // flush_busy 时, 可以继续 flush, 可以 cam 查表, 但不能继续 fill (且放弃在途 fill)
    localparam FLUSH_BUSY_CNT_MAX = 1;
    localparam FLUSH_BUSY_CNT_WIDTH = $clog2(FLUSH_BUSY_CNT_MAX + 1);

    // =====================================================================
    // TLB 状态
    // =====================================================================

    logic [SDTLB_ITEM_NUM-1:0]    tag_valid_vector;
    SDTLB_TAG_ITEM_t              tag_item  [SDTLB_ITEM_NUM];
    SDTLB_DATA_ITEM_t             data_item [SDTLB_ITEM_NUM];

    // =====================================================================
    // 查表相关
    // =====================================================================

    // 查表握手 (ST0)
    logic                         cam0_req_en;
    logic                         cam1_req_en;

    // 查表 (ST0)
    logic [SDTLB_ITEM_NUM-1:0]    cam0_hit_vector_st0;      // comb
    logic                         cam0_hit_en_st0;          // comb

    logic [SDTLB_ITEM_NUM-1:0]    cam1_hit_vector_st0;      // comb
    logic                         cam1_hit_en_st0;          // comb

    // 查表 (ST1)
    logic                         cam0_req_en_st1;          // ff
    SDTLB_REQ_ITEM_t              cam0_req_item_st1;        // ff
    logic                         cam0_hit_en_st1;          // ff
    logic [SDTLB_ITEM_NUM-1:0]    cam0_hit_vector_st1;      // ff
    SDTLB_TAG_ITEM_t              cam0_hit_tag_item_st1;    // comb

    logic                         cam1_req_en_st1;          // ff
    SDTLB_REQ_ITEM_t              cam1_req_item_st1;        // ff
    logic                         cam1_hit_en_st1;          // ff
    logic [SDTLB_ITEM_NUM-1:0]    cam1_hit_vector_st1;      // ff
    SDTLB_TAG_ITEM_t              cam1_hit_tag_item_st1;    // comb

    // 查表 (ST2)
    logic                         cam0_req_en_st2;          // ff
    SDTLB_REQ_ITEM_t              cam0_req_item_st2;        // ff
    logic                         cam0_hit_en_st2;          // ff
    logic [SDTLB_ITEM_NUM-1:0]    cam0_hit_vector_st2;      // ff
    SDTLB_TAG_ITEM_t              cam0_hit_tag_item_st2;    // ff
    SDTLB_DATA_ITEM_t             cam0_hit_data_item_st2;   // comb

    logic                         cam1_req_en_st2;          // ff
    SDTLB_REQ_ITEM_t              cam1_req_item_st2;        // ff
    logic                         cam1_hit_en_st2;          // ff
    logic [SDTLB_ITEM_NUM-1:0]    cam1_hit_vector_st2;      // ff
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

    // =====================================================================
    // 装填相关
    // =====================================================================

    logic                           fill_en;
    logic [SDTLB_ITEM_NUM-1:0]      fill_en_vector_st0;     // comb
    logic [SDTLB_ITEM_NUM-1:0]      fill_en_vector_st0_r1;  // ff
    logic [SDTLB_ITEM_NUM-1:0]      fill_en_vector_st1;     // comb
    logic [SDTLB_ITEM_NUM-1:0]      fill_en_vector_st2;     // ff

    SDTLB_FILL_ITEM_t               fill_item_st1;          // ff
    SDTLB_FILL_ITEM_t               fill_item_st2;          // ff

    logic [FILL_BUSY_CNT_WIDTH-1:0] fill_busy_cnt;
    logic                           fill_busy;

    logic                           fill_drop;              // ff

    // =====================================================================
    // 置无效 (刷新) 相关
    // =====================================================================

    logic [FLUSH_BUSY_CNT_WIDTH-1:0]  flush_busy_cnt;
    logic                           flush_busy;

    logic                           flush_en_st1;
    logic                           flush_all_st1;
    logic                           flush_sel_st1;
    logic [PA_BASE_WIDTH-1:0]       flush_sel_pa_st1;

    // =====================================================================
    // 查表相关
    // =====================================================================

    // 查表 (ST0): 组合出来的命中指示
    assign cam0_hit_en_st0 = |cam0_hit_vector_st0;
    assign cam1_hit_en_st0 = |cam1_hit_vector_st0;

    // 查表握手
    assign cam0_req_ready = ~(fill_busy | flush_busy);
    assign cam1_req_ready = ~(fill_busy | flush_busy);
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

    // =====================================================================
    // 装填相关
    // =====================================================================

    assign fill_en    = fill_valid & fill_ready & ~fill_drop;
    assign fill_busy  = fill_en | (fill_busy_cnt != '0);
    assign fill_ready = ~flush_busy;

    assign fill_en_vector_st1 = flush_busy ? '0 : fill_en_vector_st0_r1;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_en_vector_st0_r1   <= '0;
            fill_en_vector_st2      <= '0;
        end
        else begin
            fill_en_vector_st0_r1   <= fill_en_vector_st0;
            fill_en_vector_st2      <= fill_en_vector_st1;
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

    always_ff @(posedge clk) begin
        fill_item_st1 <= fill_item;
        fill_item_st2 <= fill_item_st1;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_drop <= 1'b0;
        end
        else begin
            fill_drop <= fill_valid & flush_busy;
        end
    end

    // =====================================================================
    // 置无效 (刷新) 相关
    // =====================================================================

    assign flush_busy = flush_en | (flush_busy_cnt != '0);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            flush_en_st1 <= 1'b0;
        end
        else begin
            flush_en_st1 <= flush_en;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            flush_all_st1    <= 1'b0;
            flush_sel_st1    <= 1'b0;
            flush_sel_pa_st1 <= '0;
        end
        else begin
            flush_all_st1    <= flush_all;
            flush_sel_st1    <= flush_sel;
            flush_sel_pa_st1 <= flush_sel_pa;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            flush_busy_cnt <= '0;
        end
        else if (flush_en) begin
            flush_busy_cnt <= 1'b1;
        end
        else if (flush_busy_cnt == FLUSH_BUSY_CNT_MAX) begin
            flush_busy_cnt <= '0;
        end
        else if (flush_busy_cnt != '0) begin
            flush_busy_cnt <= flush_busy_cnt + 1'b1;
        end
    end

    // =====================================================================
    // 模块例化
    // =====================================================================

    tlb_fill_pointer #(
        .TLB_ENTRY_NUMBER   (SDTLB_ITEM_NUM     )
    ) u_tlb_fill_pointer (
        .clk                (clk                ),
        .rst_n              (rst_n              ),
        .occupy_vector      (tag_valid_vector | fill_en_vector_st1  ),
        .fill_en            (fill_en            ),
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

        .flush_en           (flush_en_st1       ),
        .flush_all          (flush_all_st1      ),
        .flush_sel          (flush_sel_st1      ),
        .flush_sel_pa       (flush_sel_pa_st1   ),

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
        .N      (SDTLB_ITEM_NUM),
        .WIDTH  (SDTLB_TAG_ITEM_WIDTH)
    ) u_onehot0_mux_tag0 (
        .sel    (cam0_hit_vector_st1),
        .din    (tag_item),
        .dout   (cam0_hit_tag_item_st1)
    );

    onehot0_mux #(
        .N      (SDTLB_ITEM_NUM),
        .WIDTH  (SDTLB_TAG_ITEM_WIDTH)
    ) u_onehot0_mux_tag1 (
        .sel    (cam1_hit_vector_st1),
        .din    (tag_item),
        .dout   (cam1_hit_tag_item_st1)
    );

    onehot0_mux #(
        .N      (SDTLB_ITEM_NUM),
        .WIDTH  (SDTLB_DATA_ITEM_WIDTH)
    ) u_onehot0_mux_data0 (
        .sel    (cam0_hit_vector_st2),
        .din    (data_item),
        .dout   (cam0_hit_data_item_st2)
    );

    onehot0_mux #(
        .N      (SDTLB_ITEM_NUM),
        .WIDTH  (SDTLB_DATA_ITEM_WIDTH)
    ) u_onehot0_mux_data1 (
        .sel    (cam1_hit_vector_st2),
        .din    (data_item),
        .dout   (cam1_hit_data_item_st2)
    );

`ifdef ASSERT_ON
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // cam0_req: valid 拉高后到握手前不能撤销, 荷载保持不变
    `assert_clk(a_cam0_req_valid_hold,  ((cam0_req_valid & !cam0_req_ready) |=> cam0_req_valid))
    `assert_clk(a_cam0_req_item_stable, ((cam0_req_valid & !cam0_req_ready) |=> $stable(cam0_req_item)))

    // cam1_req
    `assert_clk(a_cam1_req_valid_hold,  ((cam1_req_valid & !cam1_req_ready) |=> cam1_req_valid))
    `assert_clk(a_cam1_req_item_stable, ((cam1_req_valid & !cam1_req_ready) |=> $stable(cam1_req_item)))

    // fill
    `assert_clk(a_fill_valid_hold, ((fill_valid & !fill_ready) |=> fill_valid))
    `assert_clk(a_fill_item_stable, ((fill_valid & !fill_ready) |=> $stable(fill_item)))

    // 装填目标必须严格 one-hot (否则这次装填会漏填 / 多填条目)
    `assert_clk(a_fill_onehot0, (fill_en |-> $onehot(fill_en_vector_st0)))

    // 两个阵列在 icg 之前收到的整拍使能同样必须严格 one-hot (组合那一份由上面的 a_fill_onehot0 管)
    `assert_clk(a_fill_tag_en_onehot0,  ((|fill_en_vector_st1) |-> $onehot(fill_en_vector_st1)))
    `assert_clk(a_fill_data_en_onehot0, ((|fill_en_vector_st2) |-> $onehot(fill_en_vector_st2)))

    // 断言真实装填 (握手成立且没有被丢弃) 之后 T+1 ~ T+3 拍内不会出现 `camN_miss_en`
    // (T+1 ~ T+2 拍禁止查表, T+3 拍的查表要到 T+4 才出 miss)
    // 注: T+0 当拍允许出 miss (那是 T-1 拍查表的结果)
    `assert_clk(a_fill_window_no_miss,
        (fill_en |=> ((cam0_miss_en | cam1_miss_en) == 1'b0) ##1
                     ((cam0_miss_en | cam1_miss_en) == 1'b0) ##1
                     ((cam0_miss_en | cam1_miss_en) == 1'b0)))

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

    // 装填的时候, fill_pa_up 必须大于等于 fill_pa_base 的低位 (否则就是非法的装填请求)
    // 口径: 看被接受的那笔装填 (fill_en) 的原始 item; Tag 里的 fill_pa_*_r 比 fill_en 晚一拍,
    //       fill_en 当拍它还是上一笔的值, 不能拿它来查"这笔请求是否合法"
    `assert_clk(a_fill_pa_range_valid, (fill_en |-> (fill_item.tag_item.pa_up >= fill_item.tag_item.pa_base[PA_UP_WIDTH-1:0])))
    `assert_clk(a_flush_sel_pa47_zero,  ((flush_en && flush_sel) |-> !flush_sel_pa[PA_BASE_WIDTH-1]))

    // 同一次软件刷新只允许一种方式: flush_en 当拍 flush_all 与 flush_sel 不能同时为 1
    `assert_clk(a_flush_exclusive, (flush_en |-> !(flush_all && flush_sel)))
`endif

endmodule

`default_nettype wire
