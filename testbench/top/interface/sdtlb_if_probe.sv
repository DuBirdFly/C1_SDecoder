// SDTLB 的探针接口 (只读): 用 bind 挂到 sdtlb 模块上, 采到的是 DUT 引脚上的真实信号
//
// 用途: monitor 只依赖这个接口, 不依赖 tb 顶层的 sdtlb_if.
//   - 以后验 SDecoder 时, sdtlb 作为子模块实例化, 同一个 bind 仍然生效, monitor 可以原样复用
//   - 探针看到的是 sdtlb 端口上的信号 (没有 wrapper 打拍了)
//
// 注意: 探针路径是 <sdtlb 实例>.u_sdtlb_if_probe_bind, tb 顶层要把这个路径上的接口实例灌给 monitor.
interface sdtlb_if_probe
import sdecoder_pkg::*;

(
    input  logic                    clk,
    input  logic                    rst_n,

    input  logic                    cam0_req_valid,
    input  logic                    cam0_req_ready,
    input  SDTLB_REQ_ITEM_t         cam0_req_item,
    input  logic                    cam0_hit_en,
    input  SDTLB_REQ_ITEM_t         cam0_hit_req_item,
    input  SDTLB_TAG_ITEM_t         cam0_hit_tag_item,
    input  SDTLB_DATA_ITEM_t        cam0_hit_data_item,
    input  logic                    cam0_miss_en,
    input  SDTLB_REQ_ITEM_t         cam0_miss_item,

    input  logic                    cam1_req_valid,
    input  logic                    cam1_req_ready,
    input  SDTLB_REQ_ITEM_t         cam1_req_item,
    input  logic                    cam1_hit_en,
    input  SDTLB_REQ_ITEM_t         cam1_hit_req_item,
    input  SDTLB_TAG_ITEM_t         cam1_hit_tag_item,
    input  SDTLB_DATA_ITEM_t        cam1_hit_data_item,
    input  logic                    cam1_miss_en,
    input  SDTLB_REQ_ITEM_t         cam1_miss_item,

    input  logic                    fill_valid,
    input  logic                    fill_ready,
    input  SDTLB_TAG_ITEM_t         fill_tag_item,
    input  SDTLB_DATA_ITEM_t        fill_data_item,

    input  logic                    flush_en,
    input  logic                    flush_all,
    input  logic                    flush_sel,
    input  logic [PA_BASE_WIDTH-1:0] flush_sel_pa
);

    timeunit      1ps;
    timeprecision 1ps;

    // 采样 DUT 引脚: 与 sdtlb_if 的 mon 块口径一致 (1step 采样)
    clocking mon @(posedge clk);
        default input #1;

        input cam0_req_valid;
        input cam0_req_ready;
        input cam0_req_item;
        input cam0_hit_en;
        input cam0_hit_req_item;
        input cam0_hit_tag_item;
        input cam0_hit_data_item;
        input cam0_miss_en;
        input cam0_miss_item;

        input cam1_req_valid;
        input cam1_req_ready;
        input cam1_req_item;
        input cam1_hit_en;
        input cam1_hit_req_item;
        input cam1_hit_tag_item;
        input cam1_hit_data_item;
        input cam1_miss_en;
        input cam1_miss_item;

        input fill_valid;
        input fill_ready;
        input fill_tag_item;
        input fill_data_item;

        input flush_en;
        input flush_all;
        input flush_sel;
        input flush_sel_pa;
    endclocking

endinterface
