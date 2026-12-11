`ifndef _SDTLB_FLUSH_SEQ_SV_
`define _SDTLB_FLUSH_SEQ_SV_

// SDTLB 置无效: 按地址只清被覆盖的条目, flush_all 清所有条目, 清完可重新装填
class SdtlbFlushSeq extends SdtlbBaseSeq;

    `uvm_object_utils(SdtlbFlushSeq)

    function new(string name = "SdtlbFlushSeq");
        super.new(name);
    endfunction

    task body();
        SdtlbItem item;

        // 一条页式 (高位 12'h010 页号 20) + 一条段式 (高位 12'h020 页号 4..8)
        fill(
            .base   (gen_pa_base(.high(12'h010), .idx(5'd20))),
            .up     (5'd20),
            .eid    (11'h001),
            .tok    (11'h002),
            .tokv   (10'h003),
            .pfn    (18'h0e0e0)
        );
        wait_cycles(.n(2));
        fill(
            .base   (gen_pa_base(.high(12'h020), .idx(5'd4))),
            .up     (5'd8),
            .eid    (11'h004),
            .tok    (11'h005),
            .tokv   (10'h006),
            .pfn    (18'h0f0f0)
        );
        wait_cycles(.n(4));

        // 段内中间地址置无效: 段条目被清, 页式条目不受影响
        flush_sel(.pa(gen_pa_base(.high(12'h020), .idx(5'd6))));
        wait_cycles(.n(4));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h020), .idx(5'd6))));
        wait_cycles(.n(2));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h010), .idx(5'd20))));
        wait_cycles(.n(4));

        // 重新装填后可命中, 数据是新的
        fill(
            .base   (gen_pa_base(.high(12'h020), .idx(5'd4))),
            .up     (5'd8),
            .eid    (11'h007),
            .tok    (11'h008),
            .tokv   (10'h009),
            .pfn    (18'h0a0a0)
        );
        wait_cycles(.n(4));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h020), .idx(5'd6))));
        wait_cycles(.n(4));

        // flush_all: 全部条目不再命中
        flush_all();
        wait_cycles(.n(4));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h020), .idx(5'd6))));
        wait_cycles(.n(2));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h010), .idx(5'd20))));
        wait_cycles(.n(4));

        // flush_all 后重新装填可命中
        fill(
            .base   (gen_pa_base(.high(12'h010), .idx(5'd20))),
            .up     (5'd20),
            .eid    (11'h00a),
            .tok    (11'h00b),
            .tokv   (10'h00c),
            .pfn    (18'h0b0b0)
        );
        wait_cycles(.n(4));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h010), .idx(5'd20))));
        wait_cycles(.n(4));

        // 同拍 查表 + flush_sel: 刷新期间查表的 ready 被拉低, 这笔请求要等刷新结束才被接受,
        //   那时条目已经被清 -> 不命中 (不会再出现 "命中被刷新条目算不算命中" 这种说不清的情况)
        item = new_item();
        set_cam0(item, gen_pa(.high(12'h020), .idx(5'd6)));
        set_flush_sel(item, gen_pa_base(.high(12'h020), .idx(5'd6)));
        send(item);
        wait_cycles(.n(4));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h020), .idx(5'd6))));
        wait_cycles(.n(4));

        // 同拍 查表 + flush_all: 同上, 请求被挡到刷新结束才被接受 -> 不命中
        item = new_item();
        set_cam0(item, gen_pa(.high(12'h010), .idx(5'd20)));
        set_flush_all(item);
        send(item);
        wait_cycles(.n(4));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h010), .idx(5'd20))));
        wait_cycles(.n(4));

        // 同拍 fill + flush_sel: 置无效当拍 fill_ready 就是 0, 这笔装填被挡到刷新结束才握手;
        //   但它在刷新期间一直挂着 (fill_drop), 握手只算数、不写 Latch:
        //   0x051 的装填不会落地 (后面的查表不命中), flush_sel 清掉的 0x050 也不命中
        fill(
            .base   (gen_pa_base(.high(12'h050), .idx(5'd4))),
            .up     (5'd4),
            .eid    (11'h0e0),
            .tok    (11'h0e1),
            .tokv   (10'h0e2),
            .pfn    (18'h0e0e0)
        );
        wait_cycles(.n(2));
        item = new_item();
        set_fill(item, gen_pa_base(.high(12'h051), .idx(5'd4)), 5'd4,
                 11'h0f0, 11'h0f1, 10'h0f2, 18'h0f0f0);
        set_flush_sel(item, gen_pa_base(.high(12'h050), .idx(5'd4)));
        send(item);
        wait_cycles(.n(6));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h051), .idx(5'd4))));
        wait_cycles(.n(2));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h050), .idx(5'd4))));
        wait_cycles(.n(4));

        // 同拍 fill + flush_all: 同上, 这笔装填在刷新期间挂着, 握手时被丢弃 -> 0x040 不命中
        item = new_item();
        set_fill(item, gen_pa_base(.high(12'h040), .idx(5'd7)), 5'd7,
                 11'h0d0, 11'h0d1, 10'h0d2, 18'h0d0d0);
        set_flush_all(item);
        send(item);
        wait_cycles(.n(6));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h040), .idx(5'd7))));
        wait_cycles(.n(4));

        // 写阵列拍碰到一次 flush_sel: 置无效期间的在途装填一律丢弃 (不管失效的是哪个地址)
        //   先填一条 0x060 的映射当失效目标, 再发一笔 0x061 的装填 (请求拍 T),
        //   紧接着在它写阵列那拍失效 0x060 那条 -> 0x061 的装填被丢
        fill(
            .base   (gen_pa_base(.high(12'h060), .idx(5'd1))),
            .up     (5'd1),
            .eid    (11'h1a0),
            .tok    (11'h1a1),
            .tokv   (10'h1a2),
            .pfn    (18'h1a1a1)
        );
        wait_cycles(.n(4));

        item = new_item();
        set_fill(item, gen_pa_base(.high(12'h061), .idx(5'd1)), 5'd1,
                 11'h1b0, 11'h1b1, 10'h1b2, 18'h1b1b1);
        send(item);
        flush_sel(.pa(gen_pa_base(.high(12'h060), .idx(5'd1))));
        wait_cycles(.n(4));

        // 0x061 的装填被丢 -> 不命中; 0x060 被失效 -> 不命中
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h061), .idx(5'd1))));
        wait_cycles(.n(2));
        cam_req(.cam0_en(1'b1), .cam0_pa(gen_pa(.high(12'h060), .idx(5'd1))));
        wait_cycles(.n(4));
    endtask

endclass

`endif // _SDTLB_FLUSH_SEQ_SV_
