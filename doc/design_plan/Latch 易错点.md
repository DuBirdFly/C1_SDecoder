# Latch 易错点

## 不该对 Latch 本身做修改

Latch 有个特性是**禁止同拍同时进行读写**, 否则可能导致数据在被稳定锁存前就被读取, 甚至引发竞争, 使电路状态变得不可预测 (甚至 Latch 的竞争行为在不同 EDA 根据中可能表现不一, 这是对仿真与综合的很大挑战)

一种可以让 Latch 同拍同时进行读写的方法是使用 **两相非重叠时钟**: 通过两个相位严格不重叠的时钟分别控制 "读 Latch" 和 "写 Latch", 确保在任何时刻, 针对同一数据通路的读和写操作发生在隔离的时间窗口内

曾经 AI 尝试使用类似于 **两相非重叠时钟** 的方法驱动 Latch, 主动让 "读 Latch" 和 "写 Latch" 分别 "与" 上时钟时钟本身 (一个用 clk, 一个用 ~clk), 这样 "读 Latch" 和 "写 Latch" 就在同一拍时钟内分到了 2 个时钟的电平区间 (一个仅 clk 高电平有效, 一个仅 clk 低电平有效)

**两相非重叠时钟**固然能解决 Latch 的同拍读写问题, 但用 Latch 主要就是为了其 "面积, 速度, 功耗" 的优势, **两相非重叠时钟**相当于把 Latch 的优势区间又给抹掉了大半, 体感上应该还不如 FF 来得好用

再者, 设计方案里明确表示了希望 RTL 工作在单时钟域下, 不希望额外引入时钟, 使用**两相非重叠时钟**违背了 spec 的初衷

事实上, 最后设计方案里给出的解决方案是, 当某一拍正在做 "写 Latch" 这个操作时, 反压 Latch 的读端口, 所以断言 "读 Latch" 和 "写 Latch" **不可能同时发生**. 这个解决方案当然是有代价的, 因为反压 Latch 的读端口时, 数据通路相当于被阻塞, 是一定程度上会影响到性能的发挥. 但是考虑到写 Latch 只会发生在 Page Walk 的完整访存之后, "写 Latch" 的概率很低, 这个代价可以被接受

## 不该在 RTL 里主动给 Latch 做打拍寄存器

这是一个仿真伴生问题, 因为仿真时一般都用 interface 的 clocking block 驱动 input 信号 (事实上因为 delta time 的问题, 不是 clocking block 也很可能导致该问题), 而 clocking block 一般会让信号的值从一个 clock 的上升沿后一点点时间一直持续到下一个 clock 的上升沿后一点点时间, 这就导致了事实上 "写 Latch" 的输入信号事实上跨越了 2 拍, 从而很可能在第二个 clock 的上升沿后面的那一点点时间里, Latch 的 write enable 输入信号还有效, 但 write data 输入信号已经发生了改变, 这就会导致仿真行为和预期不符

解决上述问题最简单的方法就是让 Latch 的 input 信号来自于 FF 而不是直接由 Testbench 驱动, 这样就能规避 testbench 和 rtl 二者本身的竞争问题 (不然去研究 IEEE SystemVerilog 手册的 "Scheduling semantics" 更是一种灾难的行为)

但是写 Testbench 时, 不能因为上述原因主动修改 rtl 的代码, 给 rtl 代码里的 Latch 前主动给 "读 Latch" 或 "写 Latch" 前加 FF 打 1 拍, 因为 RTL 对时序节拍要求一般比较严格, 尤其是 Latch 一般都在数据通路上, 打拍很可能导致其他控制通路整体要大修改 (要改也是其他地方改, 比如 SDTLB 这种 Latch 相关模块, 只需要约定 "上游保证读端口和写端口的接口信号来自于 FF" 即可满足仿真条件)

早期在 testbench 里用一个 `wrapper_sdtlb.sv` 给 sdtlb 的所有输入打 1 拍来规避这个问题 (不改进 RTL, 只改仿真环境). 现在 SDTLB 的 Latch 写窗口已经用 `sdecoder_icg` 收窄到半拍 (见 "Latch 的写使能要和写数据同源" 一节), 写使能和写数据都在低电平半拍内稳定, 这个 wrapper 已经删掉, testbench 直接例化 sdtlb

## Latch 的写使能要和写数据同源

Latch 是电平敏感的, 写使能只要在数据切换的那一小段窗口里为高就会写进去, 所以写使能不能由"会和写数据同时变化的信号"再组合出来:

- 反例 (SDTLB 里踩过): 写数据 `fill_pa_base` 和总使能 `fill_en` 来自上游 FF, 而装填目标 `fill_vector` 由另一组 FF (条目有效位) 经 `sdecoder_lod_find_first_zero` + mux 组合得到. 三者都在同一个沿更新, 但 `fill_vector` 的组合链要过若干 delta 才稳定, 于是出现 "新 `fill_en` 乘旧 `fill_vector`" 的窗口, 把这次装填的数据写进了另一个条目 (两条条目变成同一份映射). 仿真里一个 delta 的高电平就足够写一次, 这种错误用时钟沿采样的断言看不见, 只有检查存储状态的断言 (如 `$onehot0(hit_vector)`) 能抓
- 正确做法: 写使能直接由 FF 给出; 若必须是 "拍使能 & 目标 one-hot", 就把这个组合收进同一条 assign 且输入全是 FF, 中间不要再有组合节点 (老写法 `fill_en ? victim_sel : 0` 就是这样, 两个输入都是 FF, NBA 之后只求值一次)
- 电气上同样成立: 上面那个 delta 窗口就是真实电路里 "使能比数据晚到一个传播延迟", 不是纯仿真问题. 主要靠设计保证 (数据先稳住再给使能); 也可以把使能做成门控时钟 (用 ICG 单元, 它在时钟低电平期用内部 latch 采样使能, 门控时钟不会切出半拍的窄脉冲), 或改用库里带 enable / scan 的 latch 单元 (使能变成单元正式端口, 有 setup/hold 与最小脉宽约束可被 STA 检查, DFT 也可控; 但它本身不消除毛刺)

保险设计: fill_en_icg 必须是 laych_icg 的直出信号, data_ff 必须是纯粹的单 FF

```sv
sdecoder_icg u_icg (
    .CP     (clk),
    .E      (fill_en),      // (整拍信号) 可以是长组合逻辑链
    .Q      (fill_en_icg)   // (半拍信号) 不可再拼组合逻辑
);

always_latch begin
    // fill_en_icg 必须是 laych_icg 的直出信号, data_ff 必须是纯粹的单 FF
    if (fill_en_icg)
        data_latch = data_ff;
end
```

## 连续背靠背装填 Latch

因为正常情况下装填 Latch 的 fill_en 都是 1 拍整宽的 (可能核内某些超高要求的地方才会用半拍 fill), 又因为综合的时候不可能做到说 fill_en 和 fill_data 真就完全一模一样边沿, 如果真是发生了连续背靠背装填 Latch, 就很可能导致 fill_en[M] 实际装填了 fill_data[N], 或是其他更混乱的情况.

这个问题可能会被前仿掩盖, 根据 SystemVerilog 的 Scheduling semantics, 使能和数据是同一条沿上的两个 NBA 更新, always_latch 的敏感表对两者的求值顺序不确定, 不能拿仿真通过当证据

举例: 本来希望给 Latch[M] 写数据 M, 给 Latch[N] 写数据 N, 但最后 Latch[M] 和 Latch[N] 的数据都是 N

```text
"clk"        = "0....1....0....1....0....1....0....",
"fill_en[M]" = "0.......1.........0................",
"fill_en[N]" = "0..................1.........0.....",
"fill_data"  = "X.......M........N.................",
"Latch[M]"   = "X.......M........N.................",
"Latch[N]"   = "X..................N...............",
```

**解决方法 1: (不采用) 禁止连续背靠背装填 Latch, 由 SDTLB 的 `fill_ready` 反压装填来源**

写阵列那一拍既不能查表 (见 "不该对 Latch 本身做修改" 的反压), 也不能来新的装填请求, 两个方向的反压都由同一个判据 "本拍是写阵列拍" 算出

缺点是要多 1 根反压 PWU 的 `fill_ready` 信号, 可能会影响装填效率, 但 PWU 装填的概率很低, 代价可以接受

**解决方法 2: (不采用) 把 Latch 换成 FF**

不想放弃 Latch 面积小且速度快的优势

**解决方法 3: (采用) "半拍写脉冲" 或 "下降沿数据寄存器"**

- 半拍写脉冲: 例化 [`rtl/common/sdecoder_icg.sv`](rtl/common/sdecoder_icg.sv) 的 ICG (低电平半拍采样使能 + 与门), 输出接条目 Latch 的使能, 于是写窗口只有下一拍的高电平半拍; 不要用 `always_latch if (fill_en & clk) ...` 手搓时钟门控
- 下降沿数据寄存器: `always_ff (negedge clk ...) fill_data <= ...`

2026/11/23: 从 "解决方法 1" 改为 "解决方法 3" (核内标准做法)
