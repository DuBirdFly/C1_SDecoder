`ifndef _SDTLB_DRV_SV_
`define _SDTLB_DRV_SV_

// SDTLB 的 driver: 查表 / 装填是 valid / ready 握手, 置无效是 flush_en 单拍脉冲
//   每个端口一个 task, driver 里 fork-join 并行驱动 (某个端口等 ready 时不挡别的端口)
//   查表请求的 id 由 driver 自己发号 (每次 +1), scoreboard 从 monitor 采样到的 req_item 里拿
class SdtlbDrv extends uvm_driver#(SdtlbItem);

    `uvm_component_utils(SdtlbDrv)

    virtual sdtlb_if vif;

    // 查表请求号 (0 起, 每次发请求 +1)
    logic [REQ_ID_WIDTH-1:0] req_id_cnt = '0;

    function new(string name = "SdtlbDrv", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual sdtlb_if)::get(this, "", "vif", vif)) begin
            `uvm_fatal("NOVIF", "SdtlbDrv: no virtual sdtlb_if")
        end
    endfunction

    function automatic logic [REQ_ID_WIDTH-1:0] next_id();
        next_id = req_id_cnt;
        req_id_cnt = req_id_cnt + 1'b1;
    endfunction

    // 复位期间把接口输入拉低, 等复位释放
    task signal_reset();
        vif.drv.cam0_req_valid <= 1'b0;
        vif.drv.cam1_req_valid <= 1'b0;
        vif.drv.fill_valid     <= 1'b0;
        vif.drv.flush_en       <= 1'b0;
        vif.drv.flush_all      <= 1'b0;
        vif.drv.flush_sel      <= 1'b0;
        vif.drv.flush_sel_pa   <= '0;

        do @(vif.drv); while (vif.rst_n !== 1'b1);
        repeat (5) @(vif.drv);
    endtask

    task run_phase(uvm_phase phase);
        SdtlbItem rsp;

        signal_reset();

        forever begin
            seq_item_port.try_next_item(req);

            if (req == null) begin
                @(vif.drv);
            end
            else begin
                // 三个端口并行: 各自等自己的 ready, 互不阻塞
                fork
                    cam0_req_drive(req);
                    cam1_req_drive(req);
                    fill_drive(req);
                    flush_drive(req);
                    wait_drive(req);
                join

                rsp = SdtlbItem::type_id::create("rsp");
                rsp.copy(req);
                rsp.set_id_info(req);
                seq_item_port.put_response(rsp);
                seq_item_port.item_done();
            end
        end
    endtask

    // ---------------------------------------------------------------
    // 握手驱动的统一套路: 拉 valid (带 payload) -> 拍到 ready 为 1 -> 撤 valid
    //   clocking block 的 output #1 / input #1 保证不会和 DUT 抢同一个时序点
    // ---------------------------------------------------------------
    task cam0_req_drive(SdtlbItem tr);
        if (tr.cam0_req_en) begin
            vif.drv.cam0_req_valid <= 1'b1;
            vif.drv.cam0_req_item  <= '{id: next_id(), pa: tr.cam0_req_pa};
            do @(vif.drv); while (vif.drv.cam0_req_ready !== 1'b1);
            vif.drv.cam0_req_valid <= 1'b0;
        end
    endtask

    task cam1_req_drive(SdtlbItem tr);
        if (tr.cam1_req_en) begin
            vif.drv.cam1_req_valid <= 1'b1;
            vif.drv.cam1_req_item  <= '{id: next_id(), pa: tr.cam1_req_pa};
            do @(vif.drv); while (vif.drv.cam1_req_ready !== 1'b1);
            vif.drv.cam1_req_valid <= 1'b0;
        end
    endtask

    task fill_drive(SdtlbItem tr);
        if (tr.fill_en) begin
            vif.drv.fill_item  <= '{
                tag_item : '{pa_base: tr.fill_pa_base, pa_up: tr.fill_pa_up},
                data_item: '{eid: tr.fill_eid, handle_id: tr.fill_handle_id,
                             handle_value: tr.fill_handle_value, s_pfn: tr.fill_s_pfn}
            };
            vif.drv.fill_valid <= 1'b1;
            do @(vif.drv); while (vif.drv.fill_ready !== 1'b1);
            vif.drv.fill_valid <= 1'b0;
        end
    endtask

    // 置无效: flush_en 只拉高一拍, payload 在这一拍被 DUT 锁存, 下一拍才真正清条目
    // (没有 ready: 置无效永远被接收, 它自己负责让 fill_ready 拉低)
    task flush_drive(SdtlbItem tr);
        if (tr.flush_en) begin
            vif.drv.flush_en     <= 1'b1;
            vif.drv.flush_all    <= tr.flush_all;
            vif.drv.flush_sel    <= tr.flush_sel;
            vif.drv.flush_sel_pa <= tr.flush_sel_pa;
            @(vif.drv);
            vif.drv.flush_en     <= 1'b0;
            vif.drv.flush_all    <= 1'b0;
            vif.drv.flush_sel    <= 1'b0;
            vif.drv.flush_sel_pa <= '0;
        end
    endtask

    task wait_drive(SdtlbItem tr);
        if (tr.wait_cycles_en) begin
            repeat (tr.wait_cycles) @(vif.drv);
        end
    endtask

endclass

`endif // _SDTLB_DRV_SV_
