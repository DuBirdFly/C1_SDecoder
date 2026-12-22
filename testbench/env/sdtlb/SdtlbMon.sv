`ifndef _SDTLB_MON_SV_
`define _SDTLB_MON_SV_

// SDTLB 的 monitor: 逐拍采样 DUT 引脚上的握手与响应, 一拍发一个 item 给 scoreboard
//   - 请求侧: 采 valid / ready / req_item (scoreboard 用 valid&ready 判"这一拍被接受")
//   - 响应侧: 采 hit_en / hit_req/tag/data_item / miss_en / miss_item (都是 st1 的输出)
//   - 装填: 采 valid / ready 与 payload; 置无效: 采单拍脉冲 flush_en 与 payload
//   scoreboard 按拍推进参考模型 (装填 3 拍后可见、查表响应 1 拍、未命中 1 拍、置无效 2 拍生效)
class SdtlbMon extends uvm_monitor;

    `uvm_component_utils(SdtlbMon)

    virtual sdtlb_if_probe vif;
    uvm_analysis_port#(SdtlbItem) ap;

    function new(string name = "SdtlbMon", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        ap = new("ap", this);
        if (!uvm_config_db#(virtual sdtlb_if_probe)::get(this, "", "mon_vif", vif)) begin
            `uvm_fatal("NOVIF", "SdtlbMon: no virtual sdtlb_if_probe")
        end
    endfunction

    task run_phase(uvm_phase phase);
        SdtlbItem tr;

        forever begin
            @(vif.mon);

            if (vif.rst_n !== 1'b1) begin
                continue;
            end

            tr = SdtlbItem::type_id::create("tr");

            tr.cam0_req_valid     = (vif.mon.cam0_req_valid === 1'b1);
            tr.cam0_req_ready     = (vif.mon.cam0_req_ready === 1'b1);
            tr.cam0_req_item      = vif.mon.cam0_req_item;
            tr.cam0_hit_en        = (vif.mon.cam0_hit_en === 1'b1);
            tr.cam0_hit_req_item  = vif.mon.cam0_hit_req_item;
            tr.cam0_hit_tag_item  = vif.mon.cam0_hit_tag_item;
            tr.cam0_hit_data_item = vif.mon.cam0_hit_data_item;
            tr.cam0_miss_en       = (vif.mon.cam0_miss_en === 1'b1);
            tr.cam0_miss_item     = vif.mon.cam0_miss_item;

            tr.cam1_req_valid     = (vif.mon.cam1_req_valid === 1'b1);
            tr.cam1_req_ready     = (vif.mon.cam1_req_ready === 1'b1);
            tr.cam1_req_item      = vif.mon.cam1_req_item;
            tr.cam1_hit_en        = (vif.mon.cam1_hit_en === 1'b1);
            tr.cam1_hit_req_item  = vif.mon.cam1_hit_req_item;
            tr.cam1_hit_tag_item  = vif.mon.cam1_hit_tag_item;
            tr.cam1_hit_data_item = vif.mon.cam1_hit_data_item;
            tr.cam1_miss_en       = (vif.mon.cam1_miss_en === 1'b1);
            tr.cam1_miss_item     = vif.mon.cam1_miss_item;

            tr.fill_valid     = (vif.mon.fill_valid === 1'b1);
            tr.fill_ready     = (vif.mon.fill_ready === 1'b1);
            tr.fill_tag_item  = vif.mon.fill_tag_item;
            tr.fill_data_item = vif.mon.fill_data_item;

            tr.flush_en     = (vif.mon.flush_en === 1'b1);
            tr.flush_all    = (vif.mon.flush_all === 1'b1);
            tr.flush_sel    = (vif.mon.flush_sel === 1'b1);
            tr.flush_sel_pa = vif.mon.flush_sel_pa;

            check_item(tr);
            ap.write(tr);
        end
    endtask

    // 事务合法性检查 (地址空间 + 握手约定)
    function void check_item(SdtlbItem tr);
        // PA[47] = 1 是 IO 空间, 不该进 SDecoder (只处理 Mem 空间)
        if (tr.cam0_req_valid && tr.cam0_req_item.pa[PA_WIDTH-1]) begin
            `uvm_warning("PA47", $sformatf("cam0 请求地址在 IO 空间: 0x%0h", tr.cam0_req_item.pa))
        end
        if (tr.cam1_req_valid && tr.cam1_req_item.pa[PA_WIDTH-1]) begin
            `uvm_warning("PA47", $sformatf("cam1 请求地址在 IO 空间: 0x%0h", tr.cam1_req_item.pa))
        end
        if (tr.fill_valid && tr.fill_tag_item.pa_base[PA_BASE_WIDTH-1]) begin
            `uvm_warning(
                "PA47",
                $sformatf("装填地址在 IO 空间: 0x%0h", tr.fill_tag_item.pa_base)
            )
        end
        if (tr.flush_en && tr.flush_sel && vif.mon.flush_sel_pa[PA_BASE_WIDTH-1]) begin
            `uvm_warning(
                "PA47",
                $sformatf("置无效地址在 IO 空间: 0x%0h", vif.mon.flush_sel_pa)
            )
        end
        // 同一次软件刷新只允许一种方式
        if (tr.flush_en && vif.mon.flush_all && vif.mon.flush_sel) begin
            `uvm_warning("FLUSH", "flush_en 当拍 flush_all 与 flush_sel 同时为 1")
        end
    endfunction

endclass

`endif // _SDTLB_MON_SV_
