`ifndef _SDTLB_ITEM_SV_
`define _SDTLB_ITEM_SV_

// SDTLB 的总线事务: 用各端口的使能描述一拍里同时发生的事 (不再用 kind 区分)
//   cam0_req_en / cam1_req_en : 查表请求 (driver 会拉 valid 等 ready 握手), 响应由 monitor 采样
//   fill_en                   : 装填一个条目 (Page Walk 结果), 同样走 valid / ready
//   flush_en                  : 置无效单拍脉冲, 与 flush_all / flush_sel 同拍有效
//   wait_cycles_en            : 空等 wait_cycles 拍 (只在 driver 侧有意义)
//
// 后半部分是 monitor 逐拍采到的握手 / 响应现场 (scoreboard 的参考模型按拍推进)
class SdtlbItem extends uvm_sequence_item;

    `uvm_object_utils_begin(SdtlbItem)
        `uvm_field_int (cam0_req_en,                      UVM_ALL_ON)
        `uvm_field_int (cam0_req_pa,                      UVM_ALL_ON)
        `uvm_field_int (cam1_req_en,                      UVM_ALL_ON)
        `uvm_field_int (cam1_req_pa,                      UVM_ALL_ON)
        `uvm_field_int (fill_en,                          UVM_ALL_ON)
        `uvm_field_int (fill_pa_base,                     UVM_ALL_ON)
        `uvm_field_int (fill_pa_up,                       UVM_ALL_ON)
        `uvm_field_int (fill_eid,                         UVM_ALL_ON)
        `uvm_field_int (fill_handle_id,                   UVM_ALL_ON)
        `uvm_field_int (fill_handle_value,                UVM_ALL_ON)
        `uvm_field_int (fill_s_pfn,                       UVM_ALL_ON)
        `uvm_field_int (flush_en,                         UVM_ALL_ON)
        `uvm_field_int (flush_all,                        UVM_ALL_ON)
        `uvm_field_int (flush_sel,                        UVM_ALL_ON)
        `uvm_field_int (flush_sel_pa,                     UVM_ALL_ON)
        `uvm_field_int (wait_cycles_en,                   UVM_ALL_ON)
        `uvm_field_int (wait_cycles,                      UVM_ALL_ON)
        `uvm_field_int (cam0_req_valid,                   UVM_ALL_ON)
        `uvm_field_int (cam0_req_ready,                   UVM_ALL_ON)
        `uvm_field_int (cam0_req_item,                    UVM_ALL_ON)
        `uvm_field_int (cam0_hit_en,                      UVM_ALL_ON)
        `uvm_field_int (cam0_hit_req_item,                UVM_ALL_ON)
        `uvm_field_int (cam0_hit_tag_item,                UVM_ALL_ON)
        `uvm_field_int (cam0_hit_data_item,               UVM_ALL_ON)
        `uvm_field_int (cam0_miss_en,                     UVM_ALL_ON)
        `uvm_field_int (cam0_miss_item,                   UVM_ALL_ON)
        `uvm_field_int (cam1_req_valid,                   UVM_ALL_ON)
        `uvm_field_int (cam1_req_ready,                   UVM_ALL_ON)
        `uvm_field_int (cam1_req_item,                    UVM_ALL_ON)
        `uvm_field_int (cam1_hit_en,                      UVM_ALL_ON)
        `uvm_field_int (cam1_hit_req_item,                UVM_ALL_ON)
        `uvm_field_int (cam1_hit_tag_item,                UVM_ALL_ON)
        `uvm_field_int (cam1_hit_data_item,               UVM_ALL_ON)
        `uvm_field_int (cam1_miss_en,                     UVM_ALL_ON)
        `uvm_field_int (cam1_miss_item,                   UVM_ALL_ON)
        `uvm_field_int (fill_valid,                       UVM_ALL_ON)
        `uvm_field_int (fill_ready,                       UVM_ALL_ON)
        `uvm_field_int (fill_tag_item,                    UVM_ALL_ON)
        `uvm_field_int (fill_data_item,                   UVM_ALL_ON)
    `uvm_object_utils_end

    // ---------------------------------------------------------------
    // driver 侧: 描述这一拍要发什么
    // ---------------------------------------------------------------
    rand logic                          cam0_req_en;
    rand logic                          cam1_req_en;
    rand logic                          fill_en;
    // driver 侧当刺激 (单拍脉冲), monitor 侧也用它带回采到的脉冲
    rand logic                          flush_en;
    rand logic                          wait_cycles_en;

    rand logic [PA_WIDTH-1:0]           cam0_req_pa;
    rand logic [PA_WIDTH-1:0]           cam1_req_pa;

    rand logic [PA_BASE_WIDTH-1:0]      fill_pa_base;
    rand logic [PA_UP_WIDTH-1:0]        fill_pa_up;
    rand logic [EID_WIDTH-1:0]          fill_eid;
    rand logic [HANDLE_ID_WIDTH-1:0]    fill_handle_id;
    rand logic [HANDLE_VALUE_WIDTH-1:0] fill_handle_value;
    rand logic [S_PFN_WIDTH-1:0]        fill_s_pfn;

    rand logic                          flush_all;
    rand logic                          flush_sel;
    rand logic [PA_BASE_WIDTH-1:0]      flush_sel_pa;

    rand int unsigned                   wait_cycles;

    // ---------------------------------------------------------------
    // monitor 侧: 逐拍采到的握手与响应 (scoreboard 用)
    // ---------------------------------------------------------------
    logic                               cam0_req_valid;
    logic                               cam0_req_ready;
    SDTLB_REQ_ITEM_t                    cam0_req_item;
    logic                               cam0_hit_en;
    SDTLB_REQ_ITEM_t                    cam0_hit_req_item;
    SDTLB_TAG_ITEM_t                    cam0_hit_tag_item;
    SDTLB_DATA_ITEM_t                   cam0_hit_data_item;
    logic                               cam0_miss_en;
    SDTLB_REQ_ITEM_t                    cam0_miss_item;

    logic                               cam1_req_valid;
    logic                               cam1_req_ready;
    SDTLB_REQ_ITEM_t                    cam1_req_item;
    logic                               cam1_hit_en;
    SDTLB_REQ_ITEM_t                    cam1_hit_req_item;
    SDTLB_TAG_ITEM_t                    cam1_hit_tag_item;
    SDTLB_DATA_ITEM_t                   cam1_hit_data_item;
    logic                               cam1_miss_en;
    SDTLB_REQ_ITEM_t                    cam1_miss_item;

    logic                               fill_valid;
    logic                               fill_ready;
    SDTLB_TAG_ITEM_t                    fill_tag_item;
    SDTLB_DATA_ITEM_t                   fill_data_item;

    function new(string name = "SdtlbItem");
        super.new(name);
    endfunction

endclass

`endif // _SDTLB_ITEM_SV_
