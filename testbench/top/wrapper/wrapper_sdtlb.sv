`timescale 1ns/1ps

// SDTLB 的仿真 wrapper (不是 RTL):
//   把 sdtlb 的所有 input (cam* / fill* / inv*) 打 1 拍再送进未改动的 sdtlb,
//   用来验证 "整条接口打 1 拍" 这个修法的效果.
//
//   所有 input 在同一个 clk 域, 统一打拍后 fill 与 inv 仍然同拍到达阵列,
//   因此同拍 inv_all + fill 的置无效优先可以保留.
//   代价是整条接口多 1 拍延迟, tb 的请求 / 响应采样要多等一个时钟块事件.
//
//   接口统一用 sdtlb_if, tb 只跟接口打交道.
module wrapper_sdtlb
import sdecoder_pkg::*;
(
    sdtlb_if sdtlb_if
);

    // 所有 input 打 1 拍
    // 注: sdtlb_if 还没有 req_id, 这里先补 0 (env 重做时再加)
    logic                       cam0_req_en_r;
    SDTLB_REQ_ITEM_t            cam0_req_item_r;
    logic                       cam1_req_en_r;
    SDTLB_REQ_ITEM_t            cam1_req_item_r;

    logic                       fill_en_r;
    SDTLB_FILL_ITEM_t           fill_item_r;

    // 命中响应 (结构体) 拆成 sdtlb_if 的平铺信号
    SDTLB_HIT_ITEM_t            cam0_hit_item_w;
    SDTLB_HIT_ITEM_t            cam1_hit_item_w;

    logic                       inv_en_r;
    logic                       inv_all_r;
    logic                       inv_sel_r;
    logic [PA_BASE_WIDTH-1:0]   inv_sel_pa_r;

    always_ff @(posedge sdtlb_if.clk or negedge sdtlb_if.rst_n) begin
        if (!sdtlb_if.rst_n) begin
            cam0_req_en_r   <= 1'b0;
            cam0_req_item_r <= '0;
            cam1_req_en_r   <= 1'b0;
            cam1_req_item_r <= '0;

            fill_en_r   <= 1'b0;
            fill_item_r <= '0;

            inv_en_r         <= 1'b0;
            inv_all_r        <= 1'b0;
            inv_sel_r         <= 1'b0;
            inv_sel_pa_r         <= '0;
        end
        else begin
            cam0_req_en_r   <= sdtlb_if.cam0_req_en;
            cam0_req_item_r <= '{id: '0, pa: sdtlb_if.cam0_req_pa};
            cam1_req_en_r   <= sdtlb_if.cam1_req_en;
            cam1_req_item_r <= '{id: '0, pa: sdtlb_if.cam1_req_pa};

            fill_en_r <= sdtlb_if.fill_en;
            fill_item_r.tag_item.pa_base     <= sdtlb_if.fill_pa_base;
            fill_item_r.tag_item.pa_up       <= sdtlb_if.fill_pa_up;
            fill_item_r.data_item.eid        <= sdtlb_if.fill_eid;
            fill_item_r.data_item.token_id   <= sdtlb_if.fill_token_id;
            fill_item_r.data_item.token_value <= sdtlb_if.fill_token_value;
            fill_item_r.data_item.s_pfn      <= sdtlb_if.fill_s_pfn;

            inv_en_r         <= sdtlb_if.inv_en;
            inv_all_r        <= sdtlb_if.inv_all;
            inv_sel_r         <= sdtlb_if.inv_sel;
            inv_sel_pa_r         <= sdtlb_if.inv_sel_pa;
        end
    end

    // 内部仍然是未改动的 sdtlb
    sdtlb u_sdtlb (
        .clk                (sdtlb_if.clk           ),
        .rst_n              (sdtlb_if.rst_n         ),

        .cam0_req_valid     (cam0_req_en_r          ),
        // .cam0_req_ready 先悬空: env 还没有按 ready 反压的行为
        .cam0_req_item      (cam0_req_item_r        ),
        .cam0_hit_en        (sdtlb_if.cam0_hit      ),
        .cam0_hit_item      (cam0_hit_item_w        ),

        .cam1_req_valid     (cam1_req_en_r          ),
        // .cam1_req_ready 先悬空: env 还没有按 ready 反压的行为
        .cam1_req_item      (cam1_req_item_r        ),
        .cam1_hit_en        (sdtlb_if.cam1_hit      ),
        .cam1_hit_item      (cam1_hit_item_w        ),

        .fill_valid         (fill_en_r              ),
        // .fill_ready 先悬空: env 还是"发一拍 fill_en 就走", 等 env 重做时改成握手
        .fill_item          (fill_item_r            ),

        .inv_valid          (inv_en_r               ),
        // .inv_ready 先悬空: env 还没有"拉着 inv_valid 等 ready"的行为, 等 env 重做时接上
        .inv_all            (inv_all_r              ),
        .inv_sel             (inv_sel_r               ),
        .inv_sel_pa             (inv_sel_pa_r               )
    );

    assign sdtlb_if.cam0_hit_tag_item  = cam0_hit_item_w.tag_item;
    assign sdtlb_if.cam0_hit_data_item = cam0_hit_item_w.data_item;
    assign sdtlb_if.cam1_hit_tag_item  = cam1_hit_item_w.tag_item;
    assign sdtlb_if.cam1_hit_data_item = cam1_hit_item_w.data_item;

endmodule
