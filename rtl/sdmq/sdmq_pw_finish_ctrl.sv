`include "sdecoder_constants.svh"
`include "sdecoder_pkg.svh"
`default_nettype none

// Page Walk 完成控制
//   - 接收 SDPWU 返回的 PTE (`pw_finish_valid & pw_finish_ready` 握手), 同一时刻只处理 1 个
//   - 处理期间 `pw_finish_ready` 保持 0, 由本模块串行做完下面几件事:
//       1. 判定这次 PTE 是否需要装填 SDTLB
//       2. 需要装填时, 跟 SDTLB 完成 `fill_sdtlb_*` 握手
//       3. 等在途申请都落进 SDMQ 条目
//       4. 发 1 拍 `pw_finish_en`
//   - `pw_finish_en` 由条目层消费: 边带 `sdmq_start_vector` 选中的条目置起 `pw_finish`,
//     被这次 PTE 覆盖的条目置起 `pw_finish_hit`; 本模块只发使能, 不碰条目字段
//   - 发完 `pw_finish_en` 回空闲, 重新拉高 `pw_finish_ready`
//
// 装填判定
//   - 判定对象: 用边带 `pw_finish_item.sdmq_start_vector` 选出发起本次 Page Walk 的那个条目
//     (one-hot, 直接用 `sdmq_items_mux` 选出)
//   - 判定时点: 发 `fill_sdtlb_valid` 的那一拍现场判, 不要在手握拍把结论存下来
//       - `flushed` 必须现场读: 握手拍之后到发装填之间可能来 flush, 存结论就会把旧映射写进 SDTLB
//   - 三个条件同时满足才装填:
//       - `pw_finish_item.err == '0`
//       - 该条目 `pw_finish_hit == 0`
//       - 该条目 `flushed == 0`
//   - 因为本模块把 `pw_finish_en` 排在装填之后, 判 `pw_finish_hit` 时它天然还是旧值
//     (设计文档里 "同拍判定, 用握手前的 `pw_finish_hit`" 那条注可以删掉)
//   - 不装填的分支也照样要发 `pw_finish_en`: 否则发起条目的 `pw_finish` 置不起来, 条目永远弹不出
//
// 时序 (T = `fill_sdtlb_valid & fill_sdtlb_ready` 握手当拍; 不装填时 T = PTE 握手当拍)
//   - T+0: 装填握手. 同拍可能还有最后一笔 apply 申请 (来自 T-1 的查表: SDTLB 的 `camN_miss_en`
//         是 st1 寄存器的组合输出, 查表到 apply 之间只有 1 拍)
//   - T+1: 该申请已写进 SDMQ 条目 (`item.valid` 为 1), 此时发 `pw_finish_en`, 它才有资格被标记
//   - T+1 / T+2: SDTLB 处于装填窗口 (装填的 T+0/T+1/T+2 禁止查表), 不会再有新的 miss / apply
//   - 不装填的分支没有装填窗口的约束, 但仍然固定等 1 拍, 两条分支时序一致
//
// 在途申请
//   - 指 "SDTLB 已经接收、但还没在 SDMQ 条目里落地的查表请求", 目前只有 1 拍 (st0 -> st1 -> apply)
//   - 注意它在 sdmq 内部是看不见的, 所以 "T+1/T+2 不会再有新申请" 是对 SDTLB 的假设, 不是本模块
//     能自证的; 断言只能写在 sdmq 顶层 (填充握手之后 T+1/T+2 不应再有 `camN_miss_en`)
//   - 假设破了也只是少标一次 `pw_finish_hit`, 多走一次 Page Walk, 是性能问题不是功能问题
//
// 不变量 (都应当写成断言)
//   - `pw_finish_ready` 只有 IDLE 为 1, 出 IDLE 就为 0, 直到这次 PTE 处理完
//   - 每次 `pw_finish_valid & pw_finish_ready` 握手, 有且只有 1 拍 `pw_finish_en`
//   - `pw_finish_item.sdmq_start_vector` 恒为 one-hot, 且选中的条目必然 `valid & page_walk_busy`
//   - `pw_finish_item` 从条目层直通, 不另外寄存: SDPWU 保证握手完成前边带不变
//
// 端口 (还没实现, 先按下面规划)
//   - 输入:  `pw_finish_valid` / `pw_finish_item` / `items[]` (选 start 条目)
//   - 输出:  `pw_finish_ready` / `pw_finish_en` / `fill_sdtlb_valid` / `fill_sdtlb_item`
//   - 握手:  `fill_sdtlb_ready`
//   - 不需要 `camN_miss_en`: 等待拍数固定为 1, 不按实际申请个数算
//
// [IMPORTANT] Page Walk 是极小概率事件, 用状态机把整条路径串行化, 不追求吞吐
//   - IDLE       : `pw_finish_ready = 1`, 等 PTE 握手
//   - FILL       : 判装填条件, 需要装填就拉高 `fill_sdtlb_valid` 等 `fill_sdtlb_ready`
//   - WAIT_APPLY : 固定等 1 拍, 让在途申请落进 SDMQ 条目
//   - ISSUE_EN   : 发 1 拍 `pw_finish_en`, 下一拍回 IDLE

module sdmq_pw_finish_ctrl
import sdecoder_pkg::*;
(

);

endmodule

`default_nettype wire
