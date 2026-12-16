`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// Page Walk 完成控制
//   - 接收 SDPWU 返回的 PTE (`pw_finish_valid & pw_finish_ready` 握手), 同一时刻只处理 1 个
//   - 处理期间 `pw_finish_ready` 保持 0, 由本模块串行做完下面几件事:
//       1. 判定这次 PTE 是否需要装填 SDTLB
//       2. 需要装填时, 跟 SDTLB 完成 `fill_sdtlb_*` 握手
//       3. 等 1 拍, 让在途申请落进 SDMQ 条目
//       4. 发 1 拍 `pw_finish_mark_en`
//   - `pw_finish_mark_en` 由条目层消费: 边带 `sdmq_start_vector` 选中的条目置起 `pw_finish`,
//     被这次 PTE 覆盖的条目置起 `pw_finish_hit`; 本模块只给使能和边带, 不碰条目字段
//   - 发完 `pw_finish_mark_en` 回空闲, 重新拉高 `pw_finish_ready`
//
// 装填判定
//   - 判定对象: 用 PTE 边带 `sdmq_start_vector` 选出发起本次 Page Walk 的那个条目
//     (one-hot, 直接用 `sdmq_items_mux` 选出)
//   - 判定时点: PTE 握手当拍判一次, 结果锁存 (`fill_sdtlb_need`)
//       - 只判一次: valid 拉高后要保持到握手完成, 不能中途因为来 flush 就撤销
//       - `flushed` 取握手当拍的值; 握手之后才来的 flush 由 SDTLB 丢弃这次装填 (见文件头)
//   - 三个条件同时满足才装填:
//       - PTE 的 `err == '0'
//       - 该条目 `pw_finish_hit == 0`
//       - 该条目 `flushed == 0`
//     三者合起来就是 `fill_sdtlb_need` (握手当拍锁存)
//   - 因为本模块把 `pw_finish_mark_en` 排在装填之后, 判 `pw_finish_hit` 时它天然还是旧值
//   - 不装填的分支也照样要发 `pw_finish_mark_en`: 否则发起条目的 `pw_finish` 置不起来, 条目永远弹不出
//
// 时序 (T = `fill_sdtlb_valid & fill_sdtlb_ready` 握手当拍; 不装填时 T = 握手当拍判出 `!fill_sdtlb_need` 的拍)
//   - T+0: 装填握手. 同拍可能还有最后一笔 apply 申请 (来自 T-1 的查表: SDTLB 的 `camN_miss_en`
//         是 st1 寄存器的组合输出, 查表到 apply 之间只有 1 拍)
//   - T+1: 该申请已写进 SDMQ 条目 (`item.valid` 为 1), 此时发 `pw_finish_mark_en`, 它才有资格被标记
//   - T+1 / T+2: 真实装填时 SDTLB 处于装填窗口 (装填的 T+0/T+1/T+2 禁止查表), 不会再有新的
//                miss / apply; 被 SDTLB 丢弃的装填没有窗口, 见下面 "在途申请"
//   - 不装填的分支没有装填窗口的约束, 但仍然固定等 1 拍, 两条分支时序一致
//   - mark 当拍若恰好还有未落地的 apply (不装填分支或被丢弃装填的分支), 该 apply 也参与
//     本次 PTE 命中: sdmq_items 用 incoming PA 另行比较, 命中则新条目直接带 PTE 数据与 hit
//
// 在途申请
//   - 指 "SDTLB 已经接收、但还没在 SDMQ 条目里落地的查表请求", 目前只有 1 拍 (st0 -> st1 -> apply)
//   - 注意它在 sdmq 内部是看不见的, 所以 "T+1/T+2/T+3 不会再有新申请" 是对 SDTLB 的假设,
//     不是本模块能自证的; 而且 SDTLB 会丢弃 "刷新期间挂起" 的装填 (握手成立但不写 Latch,
//     不开装填窗口), 所以在 SDMQ 侧按握手断言一定会误报. 断言写在 sdtlb 内部
//     (`a_fill_window_no_miss`, 主语是真实装填 `fill_en`)
//   - 假设破了也只是少标一次 `pw_finish_hit`, 多走一次 Page Walk, 是性能问题不是功能问题
//
// 不变量 (都写成断言)
//   - `pw_finish_ready` 只有 IDLE 为 1, 出 IDLE 就为 0, 直到这次 PTE 处理完
//   - 每次 `pw_finish_valid & pw_finish_ready` 握手, 有且只有 1 拍 `pw_finish_mark_en`
//   - `fill_sdtlb_valid` 拉高后不撤销 (没握手就一直是 1), 一次 PTE 最多装填一次
//   - 装填等待期间不会有 `camN_miss_en` (`a_fill_wait_no_miss`, 刷新期间 SDTLB 挡住查表)
//   - `pw_finish_mark_item.sdmq_start_vector` 恒为 one-hot, 且选中的条目必然 `valid & page_walk_busy`
//   - `pw_finish_item` 只在握手完成前由 SDPWU 保持不变, 之后随时可能换成另一笔 PTE;
//     而装填和 `pw_finish_mark_en` 都在握手之后, 所以必须在本模块的握手拍锁存一份,
//     用锁存的 `pw_finish_mark_item` 拼 `fill_sdtlb_item` 并输出给条目层
//
// 端口
//   - 输入:  `pw_finish_valid` / `pw_finish_item` / `items[]` (选 start 条目)
//   - 输出:  `pw_finish_ready` / `pw_finish_mark_en` / `pw_finish_mark_item`
//            / `fill_sdtlb_valid` / `fill_sdtlb_item`
//   - 握手:  `fill_sdtlb_ready`
//   - 不需要 `camN_miss_en`: 等待拍数固定为 1, 不按实际申请个数算
//
// [IMPORTANT] Page Walk 是极小概率事件, 用状态机把整条路径串行化, 不追求吞吐
//   - IDLE       : `pw_finish_ready = 1`, 等 PTE 握手; 握手当拍锁存 `pw_finish_mark_item`
//                  和装填判定 `fill_sdtlb_need`
//   - FILL       : 判定成立就拉高 `fill_sdtlb_valid` 等 `fill_sdtlb_ready`; 拉高后一直保持到握手
//   - ISSUE_MARK : 发 1 拍 `pw_finish_mark_en`, 下一拍回 IDLE
//
// [IMPORTANT] `fill_sdtlb_valid` 拉高后不撤销 (常规 valid/ready 规则)
//   - 判定在握手当拍就锁死了; 等待期间 (`fill_sdtlb_ready = ~flush_busy` 为 0) 只可能是 SDTLB 在刷新,
//     那笔 PTE 可能已经被刷新改掉, 但这时也不撤 valid
//   - 改成让 SDTLB 丢弃这次装填 (见 sdtlb 的 `fill_drop` 与设计方案 "刷新" 与 "装填" 的冲突类型 1):
//     握手成立, 但不写 TAG/DATA, 也不占装填窗口
//   - 代价: 这条映射没进 SDTLB, 下次还要再走一次 Page Walk, 是性能问题不是功能问题
//   - 断言: `a_fill_valid_hold` (没握手就下一拍仍为 1), `a_fill_en_once` (一次 PTE 最多装填一次)
//

module sdmq_pw_finish_ctrl
import sdecoder_pkg::*;
(
    input  logic                    clk,
    input  logic                    rst_n,

    // Page Walk 结束: 与 SDPWU_TOP 握手, 本模块是握手的从方
    input  logic                    pw_finish_valid,
    output logic                    pw_finish_ready,
    input  SDPWU_FINISH_t           pw_finish_item,

    // 条目内容: 用 pw_finish_mark_item.sdmq_start_vector 选出本次发起 Page Walk 的条目
    input  SDMQ_ITEM_t              items               [SDMQ_DEPTH],

    // 标记条目: 握手拍锁存的边带 + 1 拍使能, 由 sdmq_items 分发给各个条目
    output SDPWU_FINISH_t           pw_finish_mark_item,
    output logic                    pw_finish_mark_en,

    // 装填 SDTLB: 与 sdtlb 的 fill_* 握手
    output logic                    fill_sdtlb_valid,
    input  logic                    fill_sdtlb_ready,
    output SDTLB_FILL_ITEM_t        fill_sdtlb_item
);

    typedef enum logic [1:0] {
        S_IDLE,
        S_FILL,
        S_ISSUE_MARK
    } State_e;

    State_e         state;

    SDMQ_ITEM_t     pw_finish_self_item;
    logic           fill_sdtlb_need;

    wire pw_finish_en  = pw_finish_valid & pw_finish_ready;
    wire fill_sdtlb_en = fill_sdtlb_valid & fill_sdtlb_ready;

    // =====================================================================
    // 发起条目: 用进来的 PTE 的 start 向量选出本次 Page Walk 的 self 条目 (one-hot, 无效时为全 0)
    //   只在 PTE 握手当拍被采样 (那一拍 `pw_finish_item` 一定有效), 其余拍的输出不用
    // =====================================================================
    sdmq_items_mux u_self_item_mux (
        .sel        (pw_finish_item.sdmq_start_vector     ),
        .items      (items                                ),
        .item       (pw_finish_self_item                  )
    );

    // =====================================================================
    // 装填判定: 握手当拍判一次, 判据里的 flushed / pw_finish_hit 取当前值
    // =====================================================================
    // 握手后 valid 要一直保持到握手完成, 所以判定不能每拍重算 (等待期间来 flush 也不撤销)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_sdtlb_need <= 1'b0;
        end
        else if (pw_finish_en) begin
            fill_sdtlb_need <= (pw_finish_item.err == '0)         &
                               !pw_finish_self_item.pw_finish_hit &
                               !pw_finish_self_item.flushed;
        end
    end

    assign fill_sdtlb_valid = (state == S_FILL) & fill_sdtlb_need;

    always_comb begin
        fill_sdtlb_item.tag_item.pa_base      = pw_finish_mark_item.pa_base;
        fill_sdtlb_item.tag_item.pa_up        = pw_finish_mark_item.pa_up;
        fill_sdtlb_item.data_item.eid         = pw_finish_mark_item.eid;
        fill_sdtlb_item.data_item.token_id    = pw_finish_mark_item.token_id;
        fill_sdtlb_item.data_item.token_value = pw_finish_mark_item.token_value;
        fill_sdtlb_item.data_item.s_pfn       = pw_finish_mark_item.s_pfn;
    end

    // =====================================================================
    // 输出
    // =====================================================================
    assign pw_finish_ready   = (state == S_IDLE);
    assign pw_finish_mark_en = (state == S_ISSUE_MARK);

    // =====================================================================
    // 握手拍锁存边带信息
    // =====================================================================
    always_ff @(posedge clk) begin
        if (pw_finish_en) begin
            pw_finish_mark_item <= pw_finish_item;
        end
    end

    // =====================================================================
    // 状态机
    // =====================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE;
        end
        else begin
            case (state)
                S_IDLE: begin
                    if (pw_finish_en) begin
                        state <= S_FILL;
                    end
                end

                S_FILL: begin
                    if (fill_sdtlb_en || !fill_sdtlb_need) begin
                        state <= S_ISSUE_MARK;
                    end
                end

                S_ISSUE_MARK: begin
                    state <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

`ifdef ASSERT_ON
    // =====================================================================
    // valid / ready 握手协议
    // =====================================================================
    // fill_sdtlb: valid 拉高后不撤销, 荷载稳定; 等待期间来 flush 也不撤
    `assert_clk(a_fill_valid_hold, ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> fill_sdtlb_valid))
    `assert_clk(a_fill_item_stable, ((fill_sdtlb_valid & !fill_sdtlb_ready) |=> $stable(fill_sdtlb_item)))

    // pw_finish 从 SDPWU 进来: valid 拉高后到握手前不能撤销, 荷载保持不变
    `assert_clk(a_pw_finish_valid_hold,  ((pw_finish_valid & !pw_finish_ready) |=> pw_finish_valid))
    `assert_clk(a_pw_finish_item_stable, ((pw_finish_valid & !pw_finish_ready) |=> $stable(pw_finish_item)))

    // ready 只在 IDLE 为 1
    `assert_clk(a_pw_finish_ready_only_idle, (pw_finish_ready |-> (state == S_IDLE)))

    // =====================================================================
    // 装填
    // =====================================================================
    // 一次 PTE 只装填一次: 握手成功当拍就离开 FILL
    `assert_clk(a_fill_en_once, ((fill_sdtlb_valid & fill_sdtlb_ready) |=> (state == S_ISSUE_MARK)))

    // =====================================================================
    // 标记
    // =====================================================================
    // mark_en 只有 1 拍
    `assert_clk(a_pw_finish_mark_single_cycle, ((state == S_ISSUE_MARK) |=> (state == S_IDLE)))

    // 锁存的 start 向量必然 one-hot
    `assert_clk(a_pw_finish_mark_start_onehot,
                (pw_finish_mark_en |-> $onehot(pw_finish_mark_item.sdmq_start_vector)))
`endif

endmodule

`default_nettype wire
