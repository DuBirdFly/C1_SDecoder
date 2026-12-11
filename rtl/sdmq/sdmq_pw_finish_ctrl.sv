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
//   - 判定对象: 用锁存边带 `pw_finish_mark_item.sdmq_start_vector` 选出发起本次 Page Walk 的那个
//     条目 (one-hot, 直接用 `sdmq_items_mux` 选出)
//   - 判定时点: 每拍组合重算 (`fill_sdtlb_needed`), 也就是发 `fill_sdtlb_valid` 的那一拍现场判
//       - `flushed` 必须现场读: 握手拍之后到发装填之间可能来 flush, 存结论就会把旧映射写进 SDTLB
//   - 三个条件同时满足才装填:
//       - `pw_finish_mark_item.err == '0`
//       - 该条目 `pw_finish_hit == 0`
//       - 该条目 `flushed == 0`
//     三者合起来记作 `fill_sdtlb_needed`
//   - 因为本模块把 `pw_finish_mark_en` 排在装填之后, 判 `pw_finish_hit` 时它天然还是旧值
//   - 不装填的分支也照样要发 `pw_finish_mark_en`: 否则发起条目的 `pw_finish` 置不起来, 条目永远弹不出
//
// 时序 (T = `fill_sdtlb_valid & fill_sdtlb_ready` 握手当拍; 不装填时 T = FILL 状态判出 `!fill_sdtlb_needed` 的拍)
//   - T+0: 装填握手. 同拍可能还有最后一笔 apply 申请 (来自 T-1 的查表: SDTLB 的 `camN_miss_en`
//         是 st1 寄存器的组合输出, 查表到 apply 之间只有 1 拍)
//   - T+1: 该申请已写进 SDMQ 条目 (`item.valid` 为 1), 此时发 `pw_finish_mark_en`, 它才有资格被标记
//   - T+1 / T+2: 真实装填时 SDTLB 处于装填窗口 (装填的 T+0/T+1/T+2 禁止查表), 不会再有新的
//                miss / apply; 被 SDTLB 丢弃的装填没有窗口, 见下面 "在途申请"
//   - 不装填的分支没有装填窗口的约束, 但仍然固定等 1 拍, 两条分支时序一致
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
//   - FILL       : 每拍现场判 `fill_sdtlb_needed`, 成立就拉高 `fill_sdtlb_valid` 等 `fill_sdtlb_ready`;
//                  等待期间 flush 到来 (`fill_sdtlb_needed` 落下) 就撤下 valid 并直接转 ISSUE_MARK
//   - ISSUE_MARK : 发 1 拍 `pw_finish_mark_en`, 下一拍回 IDLE
//
// [IMPORTANT] 本接口允许在握手之前撤销 `fill_sdtlb_valid` (与常规 valid/ready 规则不同)
//   - 原因: 装填判定要现场读 `flushed`. 判定成立之后、握手之前如果来了 flush, valid 必须落下,
//     否则会把 flush 之前的旧 PTE 写进 SDTLB; 这里的 "撤销" 就是 "这一拍不发"
//   - 撤销只可能落在 `fill_sdtlb_ready` 为 0 的拍: 让 `flushed` 变 1 的那次 flush 同时抬高 SDTLB 的
//     `flush_busy` (`fill_sdtlb_ready = ~flush_busy`), 而 `flushed` 是 FF, 比 flush 命令晚一拍
//     -> 撤销拍 ready 必为 0, 即绝不会撤销一个当拍本来能成功的握手
//   - 单调: `flushed` 只由 apply 清 0, 发起条目在途期间不会被 apply, 所以一次 PTE 最多撤一次,
//     valid 不会反复拉高拉低; 撤销之后本次 PTE 不再拉高
//   - 接收端无副作用: SDTLB 只在 `fill_en = fill_sdtlb_valid & fill_sdtlb_ready` 时推进装填指针并
//     写 TAG/DATA, `fill_sdtlb_item` 也只在握手之后才被用到, 撤掉 valid 不留痕迹
//   - 断言: `fill_sdtlb_valid |-> fill_sdtlb_needed`; 未握手的 1->0 必须发生在 `fill_sdtlb_ready` 为 0 的拍;
//     一次 PTE 里 `fill_sdtlb_valid & fill_sdtlb_ready` 最多 1 次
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
    logic           fill_sdtlb_needed;

    wire pw_finish_en  = pw_finish_valid & pw_finish_ready;
    wire fill_sdtlb_en = fill_sdtlb_valid & fill_sdtlb_ready;

    // =====================================================================
    // 发起条目: 用锁存的 start 向量选出本次 Page Walk 的 self 条目 (one-hot, 无效时为全 0)
    // =====================================================================
    sdmq_items_mux u_self_item_mux (
        .sel        (pw_finish_mark_item.sdmq_start_vector),
        .items      (items                                ),
        .item       (pw_finish_self_item                  )
    );

    // =====================================================================
    // 装填判定: 每拍组合重算, 判据里的 flushed / pw_finish_hit 都取当前值
    // =====================================================================
    assign fill_sdtlb_needed = (pw_finish_mark_item.err == '0)    &
                               !pw_finish_self_item.pw_finish_hit &
                               !pw_finish_self_item.flushed;

    // 允许在握手前撤销: 条件消失 (flush) 就落下, 见文件头的 [IMPORTANT]
    assign fill_sdtlb_valid = (state == S_FILL) & fill_sdtlb_needed;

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
                    if (fill_sdtlb_en || !fill_sdtlb_needed) begin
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
    // 装填
    // =====================================================================
    // valid 只在装填条件成立时给出
    `assert_clk(a_fill_valid_needs_cond, (fill_sdtlb_valid |-> fill_sdtlb_needed))

    // 撤销只发生在没握手过、且上一拍 ready 为 0 的拍 (flush 与多拍等待叠加)
    `assert_clk(a_fill_withdraw_only_when_busy, (($fell(fill_sdtlb_valid) &
                  !$past(fill_sdtlb_valid & fill_sdtlb_ready)) |-> !$past(fill_sdtlb_ready)))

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

    // =====================================================================
    // 握手
    // =====================================================================
    // ready 只在 IDLE 为 1
    `assert_clk(a_pw_finish_ready_only_idle, (pw_finish_ready |-> (state == S_IDLE)))
`endif

endmodule

`default_nettype wire
