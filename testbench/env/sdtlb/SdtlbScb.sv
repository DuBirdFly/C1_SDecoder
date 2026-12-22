`ifndef _SDTLB_SCB_SV_
`define _SDTLB_SCB_SV_

// SDTLB 的 scoreboard: 维护 128 条目的参考模型, 逐拍比对
//
// 时序口径 (与 RTL 一致):
//   查表   : 请求被接受 (valid & ready) 的那一拍按"当时的模型状态"预测结果;
//            第 1 拍出未命中请求 (miss_item), 第 1 拍也出命中响应 (hit_en + hit_req/tag/data_item)
//   装填   : 被接受后 3 拍才可见 (T+2 置 valid, T+3 写完 DATA); 在途期间用 occ[] 占住目标,
//            选目标规则同 sdtlb_fill_pointer (空闲优先取最低位, 满表时用轮转指针并步进)
//   置无效 : flush_en 是单拍脉冲, 当拍锁存参数, 下一拍清条目, 所以第 2 拍起模型里就查不到;
//            同一笔 flush_en 还会丢弃"上一拍刚被接受、这一拍正要写 TAG Latch"的在途装填
//   丢弃   : 刷新期间 (flush_busy) 有一笔装填的 valid 挂着, 刷新结束后它的握手会成立,
//            但 DUT 只丢不写 (valid 不能撤销, 见 sdtlb 的 fill_drop); 模型里同样不灌这条
//   刷新&查表: 刷新窗口内两路查表的 ready 必须为 0 (设计方案 "刷新" 与 "查表"), 由定向检查
//            `check_flush_cam` 逐拍盯; 激励来自 SdtlbFlushSeq 里 "同拍 查表 + 置无效" 那几笔
//
// 每拍的处理顺序: 先让到期的事件落到模型上, 再比对到期的响应, 最后接受这一拍的新事件
class SdtlbScb extends uvm_scoreboard;

    `uvm_component_utils(SdtlbScb)

    uvm_analysis_imp#(SdtlbItem, SdtlbScb) imp;

    typedef struct {
        bit                             valid;
        logic [PA_BASE_WIDTH-1:0]       pa_base;
        logic [PA_UP_WIDTH-1:0]         pa_up;
        logic [EID_WIDTH-1:0]           eid;
        logic [HANDLE_ID_WIDTH-1:0]     handle_id;
        logic [HANDLE_VALUE_WIDTH-1:0]  handle_value;
        logic [S_PFN_WIDTH-1:0]         s_pfn;
    } entry_t;

    // 一次被接受的查表请求的预测结果
    typedef struct {
        int                             due;        // 第几拍出结果
        bit                             hit;
        logic [REQ_ID_WIDTH-1:0]        id;
        logic [PA_WIDTH-1:0]            pa;
        SDTLB_TAG_ITEM_t                tag;
        SDTLB_DATA_ITEM_t               data;
    } exp_t;

    typedef struct {
        int                             due;
        int                             target;
        entry_t                         entry;
    } fill_t;

    typedef struct {
        int                             due;
        bit                             all;
        bit                             sel;
        logic [PA_BASE_WIDTH-1:0]       pa;
    } flush_t;

    entry_t  mdl[SDTLB_ITEM_NUM];
    bit      occ[SDTLB_ITEM_NUM];       // 在途装填占住的目标 (还没写进 mdl)
    int unsigned victim;                // 满表时的轮转指针

    // 与 DUT 同构的刷新窗口: flush_en 当拍 + 后 FLUSH_BUSY_CNT_MAX 拍 (sdtlb 里的 localparam)
    localparam FLUSH_BUSY_CNT_MAX = 1;

    int unsigned flush_busy_cnt = 0;    // 下一拍的刷新窗口计数
    bit          fill_drop_q    = 1'b0; // 上一拍是 "fill_valid & flush_busy" -> 这一拍握手就丢

    exp_t    hitq0[$];
    exp_t    hitq1[$];
    exp_t    missq0[$];
    exp_t    missq1[$];
    fill_t   fillq[$];
    flush_t  flushq[$];

    int cycle     = 0;
    int req_cnt   = 0;
    int hit_cnt   = 0;
    int miss_cnt  = 0;
    int fill_cnt  = 0;
    int drop_cnt  = 0;
    int flush_cam_chk_cnt = 0;          // 刷新窗口里检查过多少拍 (防止检查变成空的)
    int flush_cnt = 0;
    int err_cnt   = 0;

    function new(string name = "SdtlbScb", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        imp = new("imp", this);
        foreach (mdl[i]) begin
            mdl[i] = '{default: '0};
            mdl[i].valid = 1'b0;
            occ[i]       = 1'b0;
        end
        victim = 0;
    endfunction

    // ---------------------------------------------------------------
    // 参考模型的小工具
    // ---------------------------------------------------------------
    // 地址是否落在条目覆盖的范围内 (不含 valid)
    function automatic bit in_range(input logic [PA_WIDTH-1:0] pa, input entry_t e);
        logic [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] high;
        logic [PA_UP_WIDTH-1:0]               up;
        high = pa[PA_HIGH_LSB +: (PA_BASE_WIDTH - PA_UP_WIDTH)];
        up   = pa[PA_BASE_LSB +: PA_UP_WIDTH];
        return (high == e.pa_base[PA_BASE_WIDTH-1:PA_UP_WIDTH]) &&
               (up >= e.pa_base[PA_UP_WIDTH-1:0]) &&
               (up <= e.pa_up);
    endfunction

    // flush_sel_pa 是 PA[47:30], 直接拿 18 位比
    function automatic bit in_range_base(input logic [PA_BASE_WIDTH-1:0] base, input entry_t e);
        logic [PA_BASE_WIDTH-PA_UP_WIDTH-1:0] high;
        logic [PA_UP_WIDTH-1:0]               up;
        high = base[PA_BASE_WIDTH-1:PA_UP_WIDTH];
        up   = base[PA_UP_WIDTH-1:0];
        return (high == e.pa_base[PA_BASE_WIDTH-1:PA_UP_WIDTH]) &&
               (up >= e.pa_base[PA_UP_WIDTH-1:0]) &&
               (up <= e.pa_up);
    endfunction

    // 预测一个端口的响应; 多条命中时按 sdecoder_mux_onehot0 的行为取最后一条
    function automatic void predict(input logic [PA_WIDTH-1:0] pa,
                                    output bit hit,
                                    output SDTLB_TAG_ITEM_t tag,
                                    output SDTLB_DATA_ITEM_t data);
        hit  = 1'b0;
        tag  = '0;
        data = '0;
        for (int unsigned i = 0; i < SDTLB_ITEM_NUM; i++) begin
            if (mdl[i].valid && in_range(pa, mdl[i])) begin
                hit  = 1'b1;
                tag  = '{pa_base: mdl[i].pa_base, pa_up: mdl[i].pa_up};
                data = '{eid: mdl[i].eid, handle_id: mdl[i].handle_id,
                         handle_value: mdl[i].handle_value, s_pfn: mdl[i].s_pfn};
            end
        end
    endfunction

    // ---------------------------------------------------------------
    // 到期事件: 先落到模型上
    // ---------------------------------------------------------------
    function void apply_due_fills();
        foreach (fillq[i]) begin
            if (fillq[i].due == cycle) begin
                mdl[fillq[i].target] = fillq[i].entry;
                mdl[fillq[i].target].valid = 1'b1;
                occ[fillq[i].target] = 1'b0;
                fill_cnt++;
            end
        end
        // 丢掉已经到期的 (剩下的都比 cycle 晚)
        begin
            fill_t keep[$];
            foreach (fillq[i]) begin
                if (fillq[i].due != cycle) begin
                    keep.push_back(fillq[i]);
                end
            end
            fillq = keep;
        end
    endfunction

    function void apply_due_flushes();
        flush_t keep[$];
        foreach (flushq[i]) begin
            if (flushq[i].due == cycle) begin
                flush_cnt++;
                if (flushq[i].all) begin
                    foreach (mdl[j]) begin
                        mdl[j].valid = 1'b0;
                    end
                end
                else if (flushq[i].sel) begin
                    foreach (mdl[j]) begin
                        // 同 RTL: 匹配不看 valid, 无效条目也会被"清"一次
                        if (in_range_base(flushq[i].pa, mdl[j])) begin
                            mdl[j].valid = 1'b0;
                        end
                    end
                end
                else begin
                    err_cnt++;
                    `uvm_error("SCB_FLUSH", "置无效被接受但 flush_all / flush_sel 都是 0")
                end
            end
            else begin
                keep.push_back(flushq[i]);
            end
        end
        flushq = keep;
    endfunction

    // ---------------------------------------------------------------
    // 响应比对
    // ---------------------------------------------------------------
    // exp_req: 这一拍是否有一笔"到期的"查表请求; exp.hit: 它是否命中.
    // hit_en 只表示命中响应 (未命中的那笔只有 +1 拍的 miss 请求), 所以只有命中才该有响应
    function void check_one(input string port, input exp_t exp, input bit exp_req,
                            input logic act_en,
                            input SDTLB_REQ_ITEM_t act_req_item,
                            input SDTLB_TAG_ITEM_t act_tag_item,
                            input SDTLB_DATA_ITEM_t act_data_item);
        if (!(exp_req && exp.hit)) begin
            if (act_en) begin
                err_cnt++;
                `uvm_error(
                    "SCB_HIT",
                    $sformatf("%s 第 %0d 拍多出响应: req=%h tag=%h data=%h",
                              port, cycle, act_req_item, act_tag_item, act_data_item)
                )
            end
            return;
        end

        if (!act_en) begin
            err_cnt++;
            `uvm_error(
                "SCB_HIT",
                $sformatf("%s 第 %0d 拍缺响应: id=%0d pa=0x%0h", port, cycle, exp.id, exp.pa)
            )
            return;
        end

        hit_cnt++;
        if (act_req_item.id !== exp.id) begin
            err_cnt++;
            `uvm_error(
                "SCB_HIT",
                $sformatf("%s 响应的 id 不对: %0d / exp %0d", port, act_req_item.id, exp.id)
            )
        end
        if (act_req_item.pa !== exp.pa) begin
            err_cnt++;
            `uvm_error(
                "SCB_HIT",
                $sformatf("%s 响应的 pa 不对: 0x%0h / exp 0x%0h", port, act_req_item.pa, exp.pa)
            )
        end
        if (act_tag_item !== exp.tag) begin
            err_cnt++;
            `uvm_error(
                "SCB_HIT",
                $sformatf("%s tag 不对: %h / exp %h", port, act_tag_item, exp.tag)
            )
        end
        if (act_data_item !== exp.data) begin
            err_cnt++;
            `uvm_error(
                "SCB_HIT",
                $sformatf("%s data 不对: %h / exp %h", port, act_data_item, exp.data)
            )
        end
    endfunction

    function void check_hits(SdtlbItem tr);
        exp_t exp;
        bit   exp_en;

        // cam0
        exp_en = 1'b0;
        if ((hitq0.size() != 0) && (hitq0[0].due == cycle)) begin
            exp    = hitq0.pop_front();
            exp_en = 1'b1;
        end
        check_one("cam0", exp, exp_en, tr.cam0_hit_en,
                  tr.cam0_hit_req_item, tr.cam0_hit_tag_item, tr.cam0_hit_data_item);

        // cam1
        exp_en = 1'b0;
        if ((hitq1.size() != 0) && (hitq1[0].due == cycle)) begin
            exp    = hitq1.pop_front();
            exp_en = 1'b1;
        end
        check_one("cam1", exp, exp_en, tr.cam1_hit_en,
                  tr.cam1_hit_req_item, tr.cam1_hit_tag_item, tr.cam1_hit_data_item);
    endfunction

    function void check_miss_one(input string port, input exp_t exp, input bit exp_en,
                                 input logic act_en, input SDTLB_REQ_ITEM_t act_item);
        if (!exp_en) begin
            if (act_en) begin
                err_cnt++;
                `uvm_error("SCB_MISS", $sformatf("%s 第 %0d 拍多出未命中请求", port, cycle))
            end
            return;
        end
        if (!act_en) begin
            err_cnt++;
            `uvm_error("SCB_MISS", $sformatf("%s 第 %0d 拍缺未命中请求", port, cycle))
            return;
        end
        miss_cnt++;
        if ((act_item.id !== exp.id) || (act_item.pa !== exp.pa)) begin
            err_cnt++;
            `uvm_error(
                "SCB_MISS",
                $sformatf("%s 未命中请求不对: id=%0d pa=0x%0h / exp id=%0d pa=0x%0h",
                          port, act_item.id, act_item.pa, exp.id, exp.pa)
            )
        end
    endfunction

    function void check_miss(SdtlbItem tr);
        exp_t exp;
        bit   exp_en;

        exp_en = 1'b0;
        if ((missq0.size() != 0) && (missq0[0].due == cycle)) begin
            exp    = missq0.pop_front();
            exp_en = !exp.hit;          // 只有没命中的才发未命中请求
        end
        check_miss_one("cam0", exp, exp_en, tr.cam0_miss_en, tr.cam0_miss_item);

        exp_en = 1'b0;
        if ((missq1.size() != 0) && (missq1[0].due == cycle)) begin
            exp    = missq1.pop_front();
            exp_en = !exp.hit;
        end
        check_miss_one("cam1", exp, exp_en, tr.cam1_miss_en, tr.cam1_miss_item);
    endfunction

    // ---------------------------------------------------------------
    // 接受这一拍的新事件
    // ---------------------------------------------------------------
    function void accept_cam_port(input string port, input bit valid, input bit ready,
                                  input SDTLB_REQ_ITEM_t req);
        exp_t exp;
        if (!(valid && ready)) begin
            return;
        end
        req_cnt++;
        predict(req.pa, exp.hit, exp.tag, exp.data);
        exp.id   = req.id;
        exp.pa   = req.pa;
        exp.due  = cycle + 1;
        if (port == "cam0") begin
            hitq0.push_back(exp);
        end
        else begin
            hitq1.push_back(exp);
        end
        exp.due = cycle + 1;
        if (port == "cam0") begin
            missq0.push_back(exp);
        end
        else begin
            missq1.push_back(exp);
        end
    endfunction

    function void accept_fill(SdtlbItem tr);
        bit occ_all[SDTLB_ITEM_NUM];
        int free_idx;
        fill_t f;

        if (!(tr.fill_valid && tr.fill_ready)) begin
            return;
        end

        // 刷新期间挂起的装填: 握手成立, 但 DUT 在握手这一拍丢弃它 (不写 TAG / DATA, 不占目标)
        //   - DUT 的丢弃标志是 FF: 上一拍 `fill_valid & flush_busy` -> 这一拍握手就丢
        //   - 所以这里不能按握手往模型里灌, 否则刷新和装填一撞就误报
        if (fill_drop_q) begin
            drop_cnt++;
            `uvm_info(
                "SCB_FILL",
                $sformatf("cycle=%0d: 丢弃刷新期间挂起的装填 (pa_base=0x%0h)",
                          cycle, tr.fill_item.tag_item.pa_base),
                UVM_HIGH
            )
            return;
        end

        free_idx = -1;
        for (int unsigned i = 0; i < SDTLB_ITEM_NUM; i++) begin
            occ_all[i] = mdl[i].valid | occ[i];
        end
        for (int unsigned i = 0; i < SDTLB_ITEM_NUM; i++) begin
            if (!occ_all[i]) begin
                free_idx = int'(i);
                break;
            end
        end

        f.entry.valid        = 1'b1;
        f.entry.pa_base      = tr.fill_item.tag_item.pa_base;
        f.entry.pa_up        = tr.fill_item.tag_item.pa_up;
        f.entry.eid          = tr.fill_item.data_item.eid;
        f.entry.handle_id    = tr.fill_item.data_item.handle_id;
        f.entry.handle_value = tr.fill_item.data_item.handle_value;
        f.entry.s_pfn        = tr.fill_item.data_item.s_pfn;

        if (free_idx >= 0) begin
            f.target = free_idx;
        end
        else begin
            f.target = int'(victim);
            victim   = (victim + 1) % SDTLB_ITEM_NUM;
        end
        occ[f.target] = 1'b1;
        f.due = cycle + 3;
        fillq.push_back(f);
    endfunction

    function void accept_flush(SdtlbItem tr);
        flush_t v;
        fill_t keep[$];

        if (!tr.flush_en) begin
            return;
        end

        // 置无效期间所有在途装填都不写 TAG Latch. fill_ready 在 flush_en 当拍就拉低, 所以
        // 能被丢的只有"上一拍刚被接受、这一拍正要写 TAG"的那一笔 (它的 due 是 cycle+2).
        foreach (fillq[i]) begin
            if (fillq[i].due == (cycle + 2)) begin
                occ[fillq[i].target] = 1'b0;
                `uvm_info("SCB_FILL", $sformatf("cycle=%0d: 丢弃在途装填 target=%0d", cycle, fillq[i].target), UVM_HIGH)
            end
            else begin
                keep.push_back(fillq[i]);
            end
        end
        fillq = keep;

        // T0 锁存参数, T1 用锁存值清条目 -> 第 T+2 拍起模型里就看不到这条了
        v.due = cycle + 2;
        v.all = tr.flush_all;
        v.sel = tr.flush_sel;
        v.pa  = tr.flush_sel_pa;
        flushq.push_back(v);
    endfunction

    // ---------------------------------------------------------------
    // 刷新 & 查表的定向检查: 刷新窗口内两路查表 ready 必须都是 0
    //   - 口径来自设计方案 "刷新" 与 "查表": 刷新期间禁止查表握手, 否则 "查表命中被刷新条目"
    //     算不算命中就说不清
    //   - 窗口用本文件里与 DUT 同构的 flush_busy 复刻, 不引用 DUT 内部信号
    // ---------------------------------------------------------------
    function void check_flush_cam(SdtlbItem tr, input bit flush_busy_now);
        if (!flush_busy_now) begin
            return;
        end
        flush_cam_chk_cnt++;
        if ((tr.cam0_req_ready !== 1'b0) || (tr.cam1_req_ready !== 1'b0)) begin
            err_cnt++;
            `uvm_error(
                "SCB_FLUSH_CAM",
                $sformatf("cycle=%0d: 刷新期间 camN_req_ready 没有拉低 (cam0=%0b cam1=%0b)",
                          cycle, tr.cam0_req_ready, tr.cam1_req_ready)
            )
        end
    endfunction

    // ---------------------------------------------------------------
    function void write(SdtlbItem tr);
        // 与 DUT 同构的刷新窗口: flush_en 当拍起, 之后 flush_busy_cnt 拍内继续有效
        bit flush_busy_now;

        flush_busy_now = tr.flush_en | (flush_busy_cnt != 0);

        apply_due_fills();
        apply_due_flushes();

        check_hits(tr);
        check_miss(tr);
        check_flush_cam(tr, flush_busy_now);

        accept_cam_port("cam0", tr.cam0_req_valid, tr.cam0_req_ready, tr.cam0_req_item);
        accept_cam_port("cam1", tr.cam1_req_valid, tr.cam1_req_ready, tr.cam1_req_item);
        accept_fill(tr);
        accept_flush(tr);

        // 状态推进 (对齐 DUT 的 FF): 刷新窗口计数 + "刷新期间挂起的装填" 标记
        if (tr.flush_en) begin
            flush_busy_cnt = 1;
        end
        else if (flush_busy_cnt == FLUSH_BUSY_CNT_MAX) begin
            flush_busy_cnt = 0;
        end
        else if (flush_busy_cnt != 0) begin
            flush_busy_cnt++;
        end
        fill_drop_q = tr.fill_valid & flush_busy_now;

        cycle++;
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);

        `uvm_info(
            "SCB",
            $sformatf("cycle=%0d req=%0d hit_rsp=%0d miss=%0d fill=%0d drop=%0d flush=%0d flush_cam_chk=%0d err=%0d",
                      cycle, req_cnt, hit_cnt, miss_cnt, fill_cnt, drop_cnt, flush_cnt,
                      flush_cam_chk_cnt, err_cnt),
            UVM_LOW
        )

        if (hitq0.size() || hitq1.size() || missq0.size() || missq1.size() ||
            fillq.size() || flushq.size()) begin
            `uvm_warning("SCB", "仿真结束时还有没到期的期望, 可能有响应没被检查到")
        end

        if (flush_cam_chk_cnt == 0) begin
            `uvm_warning("SCB", "刷新窗口一拍的检查都没跑到, 定向场景 (SdtlbFlushSeq) 可能丢了")
        end

        if (err_cnt != 0) begin
            `uvm_error("SCB", $sformatf("%0d 条比对错误", err_cnt))
        end
        else begin
            `uvm_info("SCB", "sdtlb 比对全部通过", UVM_LOW)
        end
    endfunction

endclass

`endif // _SDTLB_SCB_SV_
