// SDTLB 的 driver 接口: tb 顶层例化, 直接连到 sdtlb 的端口 (不再经过 wrapper)
//
// 三个接口都是 valid / ready 握手:
//   查表 : camN_req_valid / camN_req_ready, 请求内容是 SDTLB_REQ_ITEM_t (id + pa);
//          响应比请求晚 3 拍 (camN_hit_en + camN_hit_item), 未命中请求晚 1 拍
//   装填 : fill_valid / fill_ready, 内容是 SDTLB_FILL_ITEM_t (tag + data), 4 拍装完
//   置无效: inv_valid / inv_ready, inv_all / inv_sel / inv_sel_pa 在握手当拍被 DUT 锁存
interface sdtlb_if
import sdecoder_pkg::*;

(
    input  logic                    clk,
    input  logic                    rst_n
);

    timeunit 1ps;
    timeprecision 1ps;

    // 查表端口 0 (CAM0): PA[47] = 1 是 IO 空间, SDecoder 只处理 Mem 空间
    logic                               cam0_req_valid;
    logic                               cam0_req_ready;
    SDTLB_REQ_ITEM_t                    cam0_req_item;
    logic                               cam0_hit_en;         // 命中的响应 valid
    SDTLB_HIT_ITEM_t                    cam0_hit_item;       // req_item (回带 id + pa) + tag + data
    logic                               cam0_miss_en;        // 未命中请求 (比响应早 2 拍)
    SDTLB_REQ_ITEM_t                    cam0_miss_item;

    // 查表端口 1 (CAM1): 与 CAM0 完全独立
    logic                               cam1_req_valid;
    logic                               cam1_req_ready;
    SDTLB_REQ_ITEM_t                    cam1_req_item;
    logic                               cam1_hit_en;
    SDTLB_HIT_ITEM_t                    cam1_hit_item;
    logic                               cam1_miss_en;
    SDTLB_REQ_ITEM_t                    cam1_miss_item;

    // 装填请求 (Page Walk 结果)
    logic                               fill_valid;
    logic                               fill_ready;
    SDTLB_FILL_ITEM_t                   fill_item;

    // 置无效 (刷新) 请求: inv_all / inv_sel 只在握手当拍起作用
    logic                               inv_valid;
    logic                               inv_ready;
    logic                               inv_all;
    logic                               inv_sel;
    logic [PA_BASE_WIDTH-1:0]           inv_sel_pa;

    // driver: 驱动 DUT 输入, 回读 ready / 响应
    clocking drv @(posedge clk);
        default input #1 output #1;

        output cam0_req_valid;
        output cam0_req_item;
        output cam1_req_valid;
        output cam1_req_item;

        output fill_valid;
        output fill_item;

        output inv_valid;
        output inv_all;
        output inv_sel;
        output inv_sel_pa;

        input  cam0_req_ready;
        input  cam1_req_ready;
        input  fill_ready;
        input  inv_ready;

        input  cam0_hit_en;
        input  cam0_hit_item;
        input  cam0_miss_en;
        input  cam0_miss_item;
        input  cam1_hit_en;
        input  cam1_hit_item;
        input  cam1_miss_en;
        input  cam1_miss_item;
    endclocking

    // monitor: 全部采样
    clocking mon @(posedge clk);
        default input #1 output #1;

        input  cam0_req_valid;
        input  cam0_req_ready;
        input  cam0_req_item;
        input  cam0_hit_en;
        input  cam0_hit_item;
        input  cam0_miss_en;
        input  cam0_miss_item;

        input  cam1_req_valid;
        input  cam1_req_ready;
        input  cam1_req_item;
        input  cam1_hit_en;
        input  cam1_hit_item;
        input  cam1_miss_en;
        input  cam1_miss_item;

        input  fill_valid;
        input  fill_ready;
        input  fill_item;

        input  inv_valid;
        input  inv_ready;
        input  inv_all;
        input  inv_sel;
        input  inv_sel_pa;
    endclocking

endinterface
