# SDecoder 详细设计方案

## 概述

### 基本功能

SDecoder 的核心功能是 **PA 到 SLMD 的代换**.

SDecoder 位于 User 侧 (内存物理资源的访问方), 挂在 SWLink 内, 它一方面接收从 MESH 网络传来的远端 PA 访问请求, 另一方面将这些请求转为 SLMD 并发送出去

```mermaid
flowchart LR
    subgraph CG0["CoreGroup 0"]
        C0@{ shape: procs, label: "Core" } -->|"VA"| M0["MMU"]
        M0 -->|"PA"| L0["LCPM"]
    end
    subgraph CG1["CoreGroup 1"]
        C1@{ shape: procs, label: "Core" } -->|"VA"| M1["MMU"]
        M1 -->|"PA"| L1["LCPM"]
    end
    subgraph CGN["CoreGroup N"]
        CN@{ shape: procs, label: "Core" } -->|"VA"| MN["MMU"]
        MN -->|"PA"| LN["LCPM"]
    end
    style CGN stroke-dasharray: 5 5
    subgraph SWLink
        SDEC["SDecoder"]
    end
    L0 & L1 & LN -->|"PA(远端)"| MESH["MESH"]
    MESH -->|"PA(远端)"| SDEC
    MESH <--> MC["MC"]
    MC <--> MEM["Memory"]
    SDEC -->|"SLMD"| SWITCH["Switch"]
```

图: SDecoder 在系统中的位置

### 性能要求

1. 2 路请求独立, 并行处理
2. 命中通路流水线处理, 只特殊情况下阻塞流水线
3. 设置 N 个 SDPWU, 但共用 1 组访存接口
4. 乱序响应

### 术语

表: 术语表

| 缩写 | 全称 |
| --- | --- |
| CAM | Content Addressable Memory |
| EID | Entity Identifier |
| IOR | IO Register |
| MC | Memory Controller |
| MMU | Memory Management Unit |
| MQ | Miss Queue |
| VA | Virtual Address |
| PA | Physical Address |
| PFN | Page Frame Number |
| PTBR | Page Table Base Register |
| PTE | Page Table Entry |
| PW | Page Walk |
| PWU | Page Walk Unit |
| RSVD | Reserved |
| SDecoder | SWLink Decoder |
| SDIOR | SDecoder IO Register |
| SDMQ | SDecoder Miss Queue |
| SDPWU | SDecoder Page Walk Unit |
| SDPWU_CTRL | SDPWU Control |
| SDPWU_TOP | SDPWU Top Level |
| SDT | SDecoder Table |
| TLB | Translation Lookaside Buffer |
| SDTLB | SDecoder TLB |
| SEG | Segment |
| SLA | SWLink Address |
| SLMD | SWLink Memory Descriptor |
| TokenID | Token Identifier |
| W1C | Write 1 to Clear |

### 参数

表: 参数表

| 参数 | 默认值 |
| --- | --- |
| `PA_WIDTH` | 48 |
| `PA_MEM_WIDTH` | 47 |
| `SLA_WIDTH` | 53 |
| `EID_WIDTH` | 11 |
| `TOKEN_ID_WIDTH` | 11 |
| `TOKEN_VALUE_WIDTH` | 10 |
| `REQ_ID_WIDTH` | 8 |
| `SDTLB_ENTRIES` | 128 |
| `SDMQ_DEPTH` | 8 |
| `SDIOR_DATA_WIDTH` | 64 |
| `IOR_ADDR_WIDTH` | 4 |
| `SDPWU_NUM` | 4 |
| `PW_ID_WIDTH` | `$clog2(SDPWU_NUM)` |
| `PW_RDATA_WIDTH` | 128 |
| `PW_RDATA_ERR_WIDTH` | 3 |
| `SDMQ_RSP_ERR_WIDTH` | 5 |
| `CAM_RSP_ERR_WIDTH` | 1 |

注: 暂定 4 个 SDPWU, 即 SDPWU_NUM 的数量为 4
注: PA_MEM_WIDTH = PA_WIDTH - 1 = 47, 表示 Mem 空间实际使用的 PA 位数 (PA[47] 恒为 0)

## SDecoder 微结构

### SDecoder 内部结构

2 路独立的输入请求进入同一个 SDTLB 做 CAM 查表: 命中时由对应的 SLMD_CALC_CAM 计算出 SLMD, 从该路的响应接口返回 (命中通路); 未命中时写入 SDMQ, 交由 SDPWU_TOP 做 Page Walk, 如果 Page Walk 得到合法的 PTE， 则由 SDMQ 回填 SDTLB, 同时经 SLMD_CALC_SDMQ 计算出 SLMD, 并从未命中队列响应接口返回 (未命中通路)

```mermaid
flowchart LR
    TLB@{ shape: win-pane, label: "SDTLB<br/>1 份条目, 2 组输入接口" }
    REQ0(["cam0 请求接口"]) <--> TLB
    REQ1(["cam1 请求接口"]) <--> TLB
    REQ0 -.->|"PA, id"| CALC0
    REQ1 -.->|"PA, id"| CALC1
    TLB -->|"cam0 命中"| CALC0["SLMD_CALC_CAM[0]"]
    TLB -->|"cam1 命中"| CALC1["SLMD_CALC_CAM[1]"]
    TLB -->|"cam0 未命中"| SDMQ["SDMQ"]
    TLB -->|"cam1 未命中"| SDMQ
    SDMQ <--> SDPWU
    SDPWU@{ shape: dbl-circ, label: "SDPWU_TOP<br/>(含 SDPWU_CTRL 与 N 个 SDPWU)" }
    SDPWU <-->|"读表项"| TW(["Page Walk 访存接口"])
    SDMQ -->|"回填"| TLB
    SDMQ -->|"PA, id, 附带信息"| CALC2["SLMD_CALC_SDMQ"]
    CALC0 -->|"SLMD"| RSP0(["cam0 响应接口"])
    CALC1 -->|"SLMD"| RSP1(["cam1 响应接口"])
    CALC2 -->|"SLMD"| MQRSP(["未命中队列响应接口"])
    CFG(["配置接口"]) <--> SDIOR["SDIOR<br/>配置与刷新寄存器"]
    classDef iface fill:#e1f5fe,stroke:#0288d1,color:#01579b
    class REQ0,REQ1,TW,RSP0,RSP1,MQRSP,CFG iface
```

图: SDecoder 内部结构图

各模块的职责如下:

- **SDTLB**: 快表存储模块, 全相联 CAM, 共 `SDTLB_ENTRIES` 个条目, 对外暴露 2 组输入接口 (CAM0/CAM1), 两组输入接口可以并行查表; 如果命中 SDTLB, 则走命中通路, 命中结果按来源从对应的响应接口返回; SDTLB 可被 SDMQ 回填; SDTLB 可被 SDIOR 置无效

- **SDMQ**: 共 `SDMQ_DEPTH` 个条目的未命中缓冲队列, 条目里主要存放 SDTLB 未命中的 PA 和请求源的 ID, 且会额外附带一些其他标识位; SDMQ 最多可以同拍接收 2 个 SDTLB 未命中请求; SDMQ 由年龄矩阵管理, 按年龄关系和标识位信息, 把 SDMQ 的条目从老到年轻输出给 SDPWU_TOP 做 Page Walk; SDMQ 可以用 Page Walk 返回的合法的表项回填 SDTLB; SDMQ 可以被 SDIOR 置无效; SDMQ 允许所有命中 PTE 的条目提前响应

- **SDPWU_TOP**: Page Walk 访存单元, 内含 SDPWU_CTRL 和 N 个 SDPWU (子状态机); 从 SDMQ 取最老的未命中请求, 在访存接口上发起 Page Walk 访存, 最多可以做两级 Page Walk; 每个 SDPWU 一次处理一个未命中请求; N 个 SDPWU 受 SDPWU_CTRL 控制, 分时复用 SDPWU_TOP 的访存接口和 SDMQ 的条目接口 (同一时刻每组接口最多只被 1 个 SDPWU 占用). SDPWU 在内部判定表项的合法性, 把表项连同合法性判定结果交给 SDMQ, 并由 SDMQ 回填 SDTLB; SLMD_CALC_SDMQ 负责拼装 SLMD 或返回异常响应

- **SLMD_CALC**: 计算 SLMD 的模块, 分为 3 个实例, 分别对应 cam0 命中, cam1 命中, 未命中队列响应 (SDMQ 条目弹出); 3 个实例相互独立, 每个实例只驱动对应的响应接口

- **SDIOR**: 配置 SDecoder 内部寄存器, 用于输出其他模块使用的可配置参数, 发起刷新命令, 统计异常信息等

注: SDecoder 内部结构图上只画了 SDIOR 的配置接口, SDIOR 输出的置无效 (刷新) 命令同时作用于 SDTLB 与 SDMQ, SDIOR 统计的异常信息从 SDecoder 顶层输出, 详细内容见后续章节

### 接口分组

表: 接口分组表

| 接口信号 | 定位 | 方向 | 说明 |
| --- | --- | --- | --- |
| `cam0_req_*` | Slave | 输入 | 上游 master 发起的请求 |
| `cam0_rsp_*` | Slave | 输出 | cam0 命中时返回 SLMD |
| `cam1_req_*` | Slave | 输入 | 上游 master 发起的请求 |
| `cam1_rsp_*` | Slave | 输出 | cam1 命中时返回 SLMD |
| `sdmq_rsp_*` | Slave | 输出 | 未命中队列的响应, 条目从 SDMQ 弹出后返回的 SLMD 或错误 |
| `pw_mem_raddr*` | Master | 输出 | Page Walk 访存请求, 读地址通道, N 个 SDPWU 共用 |
| `pw_mem_rdata*` | Master | 输入 | Page Walk 访存响应, 读数据通道, N 个 SDPWU 共用 |
| `ior_*` | Slave | 输入 / 输出 | 配置内部的寄存器 |

各接口逐信号的定义见 "接口信号" 一节; 另有 `clk` / `rst_n`, 整个 SDecoder 工作在单时钟域下

除寄存器配置接口外, 其余接口均采用 valid-ready 握手, 信号名为 `*valid` / `*ready` 风格. valid-ready 握手完成于 `valid` 与 `ready` 同时为高的上升沿, 要求 `valid` 不得组合依赖 `ready`, 且 `valid` 拉高后到握手完成前荷载保持不变

由于响应**不**保序, 为了使请求和响应能够匹配, 请求和响应接口都需要带 id 号, **且同一时刻在途的 id 必须唯一**, 上游只能按 id 进行匹配, 不能依赖响应顺序进行匹配

注: 乱序响应示例: 先到的请求未命中 SDTLB, 经过长时间 Page Walk 后才能响应, 但后到的请求如果命中 SDTLB, 则会先返回这个后到的命中 SDTLB 的响应

### 命中通路

1. 接收: cam0 和 cam1 两组接口独立握手, 两路可以同拍并行接收请求
2. 命中: 两路 cam 请求对 SDTLB 进行条目查询, 命中后将 data 输出
3. 计算: 将 data, PA, id 送到对应的 SLMD_CALC 模块, 计算出 SLMD

注: CAM 命中到响应输出的通路不设 FIFO, `SLMD_CALC_CAM[n]` 接收 data, PA, id 后, 拼装成 SLMD 输出到响应接口上. SDTLB 的查表本身是 3 拍流水 (见 SDTLB 一节的 "访问条目"), 所以 `data` 比请求晚 3 拍到达; `PA` / `id` 要由顶层按同样的拍数对齐后才能送进 `SLMD_CALC_CAM`

注: 由于不设 FIFO, 所以上级模块应尽快从响应接口取走数据, 取走不及时会反压该路的请求接口 (请求端 ready 拉低); 如果上游有能力做到无条件接收响应, 则可以在例化 SDecoder 时将响应端的 ready 信号置为常 1

注: 命中通路通常情况下无阻塞, 会阻塞请求源请求的情况有 3 种:

1. 响应接口数据无法被取走 (ready 为 0)
2. SDMQ 将满, 避免队列溢出
3. 装填 SDTLB 的当拍 (SDTLB 采用 Latch, 不支持同拍读写; 该拍由 SDecoder 顶层反压请求接口的 ready 信号)

### 未命中通路

1. 接收: cam0 和 cam1 两组接口独立握手, 两路可以同拍并行接收请求
2. 未命中: SDTLB 在查表流水的 st1 给出 `camN_miss_en` / `camN_miss_pa` / `camN_miss_id` (比命中响应早 2 拍), cam0 和 cam1 的未命中都写入同一个 SDMQ, 支持同拍写入 2 个请求, 只要 SDMQ 还有足够的空间就可以接收请求
   1. 由于 2 路共用 SDMQ, 且 2 路 cam 请求机会均等, 所以 SDMQ 将满时同时反压 2 路 cam 请求
3. Page Walk: SDPWU_TOP 从 SDMQ 取请求, 并分发给空闲的 SDPWU 做 Page Walk
   1. SDMQ 按年龄从老到年轻取请求, 仲裁到空闲的 SDPWU 后, 把该条目标记为 pw_start
   2. 每个 SDPWU 一次只能处理一个未命中请求, 最多通过 2 次访存获取到 PTE
   3. SDPWU 完成 Page Walk 后, 在 SDPWU 内部判定表项合法性, 并将 PTE 连同合法性判定结果交给 SDMQ
4. SDMQ 接收 PTE
   1. 所有 SDPWU 复用一套访存接口, 所以断言 SDMQ 一拍最多接收 1 个 PTE
   2. 握手当拍只接收 PTE, 不改条目状态; 之后由 `sdmq_pw_finish_ctrl` 串行处理 (先装填, 再标记)
5. 装填 SDTLB
   1. 如果满足装填条件 `!illegal & !pw_finish_hit & !flushed` (见 SDMQ 一节的 "装填 SDTLB"), 则用该 PTE 装填 SDTLB; 否则不装填 (避免重复装填 SDTLB)
6. 标记 SDMQ 条目
   1. 按边带信号里带回的 start 向量 (one-hot), 置起对应条目的 pw_finish
   2. CAM 所有 SDMQ 条目, 将命中条目都标记 pw_finish_hit, 且附带用于拼装 SLMD 的信息
7. 响应 SLMD
   1. SLMD_CALC_SDMQ 通过 `sdmq_pop_valid` / `sdmq_pop_ready` 从 SDMQ 取走可响应的最老条目, 握手后 SDMQ 在下一拍把该条目的 valid 置为 0
   2. SLMD_CALC_SDMQ 在握手当拍拼装 SLMD, 用 FF 寄存后, 再在响应接口上完成 valid / ready 握手

## 模块详细设计

### SDPWU_TOP

#### 地址划分

从 Core 的角度看, 虚地址 VA 为 53 位, 物理地址 PA 为 48 位. PA[47] 用于区分地址空间:

- PA[47] = 0: Mem 空间, 共 128 TB
- PA[47] = 1: IO 空间, 共 128 TB

SDecoder 只处理 Mem 空间, 因此断言 PA[47] 恒为 0, 实际有用的是 PA[46:0]; 不过虽然 PA[47] 恒为 0, 但现在 Page Table 中仍然保留该位:

1. 一级表的基地址 IOR.SDecoder_PTBR.SDT_L1_BASE[47]
2. 二级表的基地址 PTE.SDT_L2_BASE[47]

所以对于一个 PA 请求, 其位域划分如下:

表: PA 请求位域划分表

| 名称 | 位域 | 说明 |
| --- | --- | --- |
| 地址空间标识 | [47] | 0: Mem 空间, 1: IO 空间 |
| 一级表索引 | [46:35] | 一级表条目**最大**覆盖 32GB |
| 二级表索引 | [34:30] | 二级表条目**固定**覆盖 1GB |
| 页内偏移 | [29:0] | 原样透传到 SLA[29:0], 不参与查表 |

软件约束:

1. 代换表必须存放在本芯片的本地 HBM / DDR 上, 不允许存放在远端池化内存中. 否则读表本身就会变成一次远端访问, 会经过一次 SWLink 环回
2. 代换表在内存中的基地址对界 (要求): 硬件只使用基地址的高位, 不对对界做检查
   1. IOR.SDecoder_PTBR.SDT_L1_BASE 按 16B 对界 (一级条目大小为 16B)
   2. PTE.SDT_L2_BASE 按 8B 对界 (二级条目大小为 8B)
3. PA 查表的索引是"基地址 + 索引 × 条目宽度", 一级表本身基地址 IOR.SDecoder_PTBR.SDT_L1_BASE 由软件填写 IO 寄存器, 二级表基地址 PTE.SDT_L2_BASE 由一级表条目提供

#### 一级表条目

表: 一级表条目表

| 位域 | 位宽 | 名称 | 说明 |
| --- | --- | --- | --- |
| [127:112] | 16 | RSVD | 保留 |
| [111:67] | 45 | PTE.SDT_L2_BASE[47:3] | 二级表基地址字段 |
| [66:56] | 11 | EID[10:0] | SLMD 的组成部分 |
| [55:45] | 11 | TokenID[10:0] | SLMD 的组成部分 |
| [44:35] | 10 | TokenValue[9:0] | SLMD 的组成部分 |
| [34:12] | 23 | S_PFN[52:30] | 段式代换的 SLA 基址, 以 1GB 对界 |
| [11:7] | 5 | SEG_LEN[34:30] | 段长度, 以 1GB 对界 |
| [6:2] | 5 | SEG_BASE[34:30] | 段基址, 以 1GB 对界 |
| [1] | 1 | Type | 1: 该 32GB 区间存在 1 个段式映射; 0: 该 32GB 区间均为页表 |
| [0] | 1 | Valid | 条目有效位 |

注: 一级表的条目宽度为 16B (128 bit)
注: SEG_LEN 实际上是段表偏移, 其含义类似 AXI 的 AxLEN, 实际段的长度为 (SEG_LEN + 1) * 1GB
注: 段表下界为 SEG_BASE, 上界为 SEG_BASE + SEG_LEN
注: 一级表是 "段页混合" 式的表. 每个 Type 为 1 的 32GB 区间内段式映射有且仅有 1 个, 但在二级表内同时还可以有 0/1/N 个页式映射; Type 为 0 时区间全部为页式映射
注: 优先查段式映射, 不命中再去查二级表
注: 因为段式映射命中时不再访问二级表, 因此 SLMD 的 EID / TokenID / TokenValue 直接取一级表条目自身的字段

- 一级表条目地址
  - 按条目大小对界 (16B), 因此断言 IOR.SDecoder_PTBR.SDT_L1_BASE[3:0] 为 4'h0, 硬件取 {IOR.SDecoder_PTBR.SDT_L1_BASE[47:4], 4'h0}, 低 4 位忽略
  - 一级表条目地址 = {IOR.SDecoder_PTBR.SDT_L1_BASE[47:4], 4'h0} + PA[46:35] * 16

<br>

- 一级表命中条件
  - 一级表条目 Valid 位为 1
  - 一级表条目 Type 位为 1
  - SEG_BASE[34:30] <= PA[34:30] <= SEG_BASE[34:30] + SEG_LEN[34:30]

<br>

- 一级表命中计算 SLA
  - SLA[52:30] = S_PFN[52:30] + (PA[34:30] - SEG_BASE[34:30])
  - SLA[29:0] = PA[29:0]

<br>

- 软件约束, 不能写非法的一级表条目
  - SEG_BASE + SEG_LEN > 31
  - S_PFN[52:30] + (PA[34:30] - SEG_BASE[34:30]) 溢出

#### 二级表条目

表: 二级表条目表

| 位域 | 位宽 | 名称 | 说明 |
| --- | --- | --- | --- |
| [63:56] | 8 | RSVD | 保留 |
| [55:45] | 11 | EID[10:0] | SLMD 的组成部分 |
| [44:34] | 11 | TokenID[10:0] | SLMD 的组成部分 |
| [33:24] | 10 | TokenValue[9:0] | SLMD 的组成部分 |
| [23:1] | 23 | S_PFN[52:30] | 页式代换的 SLA 基址, 以 1GB 对界 |
| [0] | 1 | Valid | 二级条目有效位 |

注: 二级表条目宽度 8B (64 bit)

- 二级表条目地址
  - 按条目大小对界 (8B), 因此断言 PTE.SDT_L2_BASE[2:0] 为 3'h0, 硬件取 {PTE.SDT_L2_BASE[47:3], 3'h0}, 低 3 位忽略
  - L2 条目地址 = {PTE.SDT_L2_BASE[47:3], 3'h0} + PA[34:30] * 8

<br>

- 二级表命中条件 (三条须同时满足)
  - 一级表条目 Valid = 1 (否则认为是缺页异常, 可能是因为软件忘记布表)
  - 一级表未命中段式映射 (Type = 0, 或 PA 不在 `SEG_BASE` ~ `SEG_BASE + SEG_LEN` 表示的段范围内)
  - 二级表条目 Valid = 1 (否则认为是缺页异常, 可能是因为软件忘记布表)

<br>

- 二级表命中计算 SLA
  - SLA[52:30] = S_PFN[52:30]
  - SLA[29:0] = PA[29:0]

#### SDPWU_CTRL

SDPWU_CTRL 是 SDPWU_TOP 的控制单元, 负责控制 N 个 SDPWU 的启动

SDPWU_CTRL 每拍检查有没有空闲的 SDPWU; 有空闲时向 SDMQ 发起 `pw_start_valid` / `pw_start_ready` 握手, SDMQ 用 Age Selector 组合选出可 Page Walk 的最老条目, 握手当拍把该条目标记为 `pw_start`, 随后 SDPWU_CTRL 用轮转仲裁从空闲 SDPWU 中选出 1 个, 把请求分配给它并启动 Page Walk

```mermaid
flowchart TD
    SDMQ["SDMQ"]
    CTRL["SDPWU_CTRL"]
    SDPWU0(("SDPWU[0]"))
    SDPWU1(("SDPWU[1]"))
    SDPWUN(("SDPWU[N]"))
    SEL(["onehot 选择器"])
    CTRL -->|"pw_start_valid &<br/>pw_start_ready"| SDMQ
    CTRL -->|"pw_start_valid[0] &<br/>pw_start_ready[0]"| SDPWU0
    CTRL -->|"pw_start_valid[1] &<br/>pw_start_ready[1]"| SDPWU1
    CTRL -->|"pw_start_valid[N] &<br/>pw_start_ready[N]"| SDPWUN
    SDPWU0 -->|"pw_finish_valid[0] &<br/>pw_finish_ready[0]"| SEL
    SDPWU1 -->|"pw_finish_valid[1] &<br/>pw_finish_ready[1]"| SEL
    SDPWUN -->|"pw_finish_valid[N] &<br/>pw_finish_ready[N]"| SEL
    SEL -->|"pw_finish_valid &<br/>pw_finish_ready"| SDMQ
    classDef gray fill:#d9d9d9,stroke:#666666,color:#000000
    classDef orange fill:#fcd5b4,stroke:#c55a11,color:#000000
    class SDMQ gray
    class CTRL,SDPWU0,SDPWU1,SDPWUN,SEL orange
    style SDPWU0 stroke-dasharray: 5 5
    style SDPWU1 stroke-dasharray: 5 5
    %% 边的编号按上面声明的顺序: 0=CTRL->SDMQ, 1/2=CTRL->SDPWU[0/1], 3=CTRL->SDPWU[N],
    %%   4/5=SDPWU[0/1]->SEL, 6=SDPWU[N]->SEL, 7=SEL->SDMQ
    linkStyle 1,2,4,5 stroke-dasharray: 5 5
```

图: SDPWU_CTRL 与 SDPWU 的连接关系

所有 SDPWU 复用一套访存接口, 所以断言 SDMQ 一拍最多接收 1 个 PTE. 所以用一个 onehot 选择器将 N 个 "SDPWU 完成 Page Walk 的输出" 合并为 1 个, 并把 `pw_finish_ready` 按同一路选择送回去, 没被选中的 SDPWU 阻塞在 `FINISH` 状态等待握手

注: SDMQ 不保证随时都能接收 `pw_finish_valid` (可能同时还要处理弹出 / 装填), 所以 `pw_finish_ready` 由 SDMQ 给出, 可以为 0; 被选中的 SDPWU 在 `FINISH` 状态等握手完成, 握手完成前边带信息保持不变

```mermaid
flowchart LR
    RSP("访存接口<br/>(读响应)") --> ROUTER["路由"]
    ROUTER -->|"读响应"| SDPWU0(("SDPWU[0]"))
    ROUTER -->|"读响应"| SDPWU1(("SDPWU[1]"))
    ROUTER -->|"读响应"| SDPWUN(("SDPWU[N]"))
    SDPWU0 -->|"读请求"| ARB["仲裁"]
    SDPWU1 -->|"读请求"| ARB
    SDPWUN -->|"读请求"| ARB
    ARB --> REQ("访存接口<br/>(读请求)")
    classDef iface fill:#e1f5fe,stroke:#0288d1,color:#01579b
    class RSP,REQ iface
```

图: SDPWU 复用一套访存接口示意图

#### SDPWU

每个 SDPWU 是一个独立的 Page Walk 子状态机, 由 SDPWU 模块实现, 每个 SDPWU 一次只能处理一个未命中请求, 最多通过 2 次访存获取到 PTE

```mermaid
flowchart LR
    subgraph SUB["SDPWU"]
        IDLE["IDLE"] --> WALK["Page Walk"] --> FINISH["FINISH"]
        FINISH --> IDLE
    end
    subgraph HS_START["start 握手"]
        direction TB
        S_VALID("pw_start_valid")
        S_READY("pw_start_ready")
    end
    subgraph HS_FINISH["finish 握手"]
        direction TB
        F_VALID("pw_finish_valid")
        F_READY("pw_finish_ready")
    end
    HS_START <--> IDLE
    FINISH <--> HS_FINISH
    WALK <--> TW(["访存接口"])
    classDef iface fill:#ffffff,stroke:#0288d1,color:#01579b
    classDef state fill:#ede9fe,stroke:#7c3aed,color:#3b0764
    class S_VALID,S_READY,F_VALID,F_READY,TW iface
    class IDLE,WALK,FINISH state
    style SUB fill:#faf5ff,stroke:#a78bfa
    style HS_START,HS_FINISH fill:#e1f5fe,stroke:#0288d1,rx:12px
```

图: SDPWU 的接口

上图 SDPWU 内的 "IDLE, Page Walk, FINISH" 是 SDPWU 内部状态机的示意. 其中, IDLE 和 FINISH 是 SDPWU 内实际存在的状态机, Page Walk 是多级访存多个状态机状态的示意

SDPWU 的开始和结束都用 valid+ready 握手

- pw_start_valid 是 SDPWU 的输出, pw_start_ready 是 SDPWU 的输入
- pw_finish_valid 是 SDPWU 的输出, pw_finish_ready 是 SDPWU 的输入; valid 在 `FINISH` 里保持到握手完成, 握手完成前随 valid 一起给出的边带信息也保持不变 (边带信息主要包括 "本次 Page Walk 的 start 向量 (one-hot)", "PTE 结果" 以及 "Page Walk 途中的错误信息")

```mermaid
flowchart TD
    IDLE
    IDLE -->|"pw_start_valid & pw_start_ready"| SDT_L1_RD_ADDR
    SDT_L1_RD_ADDR --> SDT_L1_RD_DATA
    SDT_L1_RD_DATA --> SDT_L1_ITEM_CHK
    SDT_L1_ITEM_CHK -->|"illegal"| FINISH
    SDT_L1_ITEM_CHK -->|"!illegal & !hit"| SDT_L2_RD_ADDR
    SDT_L1_ITEM_CHK -->|"!illegal & hit"| FINISH
    SDT_L2_RD_ADDR --> SDT_L2_RD_DATA
    SDT_L2_RD_DATA --> SDT_L2_ITEM_CHK
    SDT_L2_ITEM_CHK -->|"illegal"| FINISH
    SDT_L2_ITEM_CHK -->|"!illegal"| FINISH
    FINISH -->|"pw_finish_valid & pw_finish_ready"| IDLE
```

图: SDPWU 状态机

状态说明:

- `IDLE`: 空闲, 拉高 `pw_start_valid` 向 SDPWU_CTRL 申请新的未命中请求; 在 SDPWU_CTRL 拉高 `pw_start_ready` 完成握手后, 进入 Page Walk
- `SDT_L1_RD_ADDR`/`SDT_L1_RD_DATA`: 访问一级表, 读一级表表项
- `SDT_L1_ITEM_CHK`: 根据一级表表项判定 `illegal` 与段式命中 (详细状态转移关系见后面的状态转移表)
- `SDT_L2_RD_ADDR`/`SDT_L2_RD_DATA`: 访问二级表, 读二级表表项
- `SDT_L2_ITEM_CHK`: 根据二级表表项判定 `illegal` 与页式命中 (详细状态转移关系见后面的状态转移表)
- `FINISH`: Page Walk 结束, 拉高 `pw_finish_valid` 并给出本次 Page Walk 的边带信息, 等 `pw_finish_ready` 握手完成后回 `IDLE`

`illegal` 是 PTE 结果的统一非法标志, 下表描述了可能出现的非法情况, 这些情况都会通过 Page Walk 完成时的边带信息一并输出

表: PTE illegal 说明表

| 非法情况 | 说明 |
| --- | --- |
| pw_ctrl_err | page walk 发生控制错 |
| pw_data_ecc_err | page walk 发生数据 ECC 多错 (multi-ecc error) |
| pw_oob_access | page walk out-of-bounds access, 页表地址越界 |
| pw_pte_malformed | page walk 返回的 PTE 字段取值非法 |
| pw_pte_page_fault | 缺页异常, PTE 未建立 (Valid = 0) |

注: 目前 `SDT_L1_ITEM_CHK` 判断 `pw_pte_malformed` 的情况是段的 1GB 上界超出一级表表项的 32GB 区间, 即 `SEG_BASE + SEG_LEN > 31`

注: SDT_L2_ITEM_CHK 目前不判断 PTE 是否存在字段取值非法 (即 `pw_pte_malformed`) 的情况, 因为目前只要 SDT_L2 的 PTE 的 valid 不是 0, 其他 PTE 字段无论软件怎么填都没事

表: `SDT_L1_ITEM_CHK` 状态转移表

| illegal | Type | hit | 行为 |
| --- | --- | --- | --- |
| 1 | X | X | 非法 PTE 结果, Page Walk 结束 |
| 0 | X | 0 | 该 32GB 区间不存在段式映射或段式映射未命中, 前往访问二级表 |
| 0 | 1 | 1 | 段式映射命中, Page Walk 结束 |

表: `SDT_L2_ITEM_CHK` 状态转移表

| illegal | 行为 |
| --- | --- |
| 1 | 非法 PTE 结果, Page Walk 结束 |
| 0 | 二级表 (页表) 命中, Page Walk 结束 |

#### 装填 SDTLB

[TODO] 考虑还是让 SDPWU 装填 SDTLB (而不是 SDMQ)
[TODO] 好像让 SDMQ 装填 SDTLB 也挺好， 接口会更清晰

**情况 1**

1. SDPWU 完成 Page Walk 拿到 PTE 后, 得到非法 PTE
2. **不装填** SDTLB
3. **仅装填** 发起此次 Page Walk 的 SDMQ 条目的 `pw_*` 字段

**情况 2**

1. SDPWU 完成 Page Walk 拿到 PTE 后, 得到合法 PTE
2. 先判断这次是否有必要对 SDTLB 进行装填
   1. 如果 SDMQ 里发起 Page Walk 的那个条目
3. 先用 `fill_valid` 和 `fill_ready` 和 SDTLB 握手, 





### SDMQ

#### 微结构

```mermaid
flowchart LR
    SDIOR["SDIOR"]
    SDTLB["SDTLB"]
    AGE["Age Matrix"]
    SEL_POP["Age Selector"]
    SEL_PW["Age Selector"]
    CALC["SLMD_CALC_SDMQ"]
    RSP(["sdmq_rsp_valid<br/>sdmq_rsp_ready"])
    CTRL["SDPWU_CTRL"]
    SDPWUN(("SDPWU[N]"))
    CALC <--> RSP
    AGE --> SEL_POP
    SEL_POP -->|"sdmq_pop_valid"| CALC
    CALC -->|"sdmq_pop_ready"| AGE
    SDIOR -->|"软件置无效"| AGE
    SDTLB -->|"cam0 未命中"| AGE
    SDTLB -->|"cam1 未命中"| AGE
    AGE -->|"装填 SDTLB"| SDTLB
    AGE --> SEL_PW
    CTRL -->|"pw_start_valid"| SEL_PW
    SEL_PW -->|"pw_start_ready"| CTRL
    SDPWUN -->|"pw_finish_valid"| AGE
    classDef gray fill:#d9d9d9,stroke:#666666,color:#000000
    classDef orange fill:#fcd5b4,stroke:#c55a11,color:#000000
    classDef iface fill:#e1f5fe,stroke:#0288d1,color:#01579b
    class SDIOR,SDTLB,CALC,CTRL gray
    class AGE,SEL_POP,SEL_PW orange
    class RSP iface
```

图: SDMQ 的内部结构

注: SDMQ 使用年龄矩阵进行管理
注: 两路 CAM 未命中的请求可以同拍装填 SDMQ 条目, `age_matrix` 随之更新年龄关系
注: 按年龄挑出最老的需要 Page Walk 的条目, 送给 SDPWU_TOP 做 Page Walk
注: 按年龄挑出最老的可以响应输出的条目, 送给 SLMD_CALC_MQ 做 SLMD 拼装或返回异常响应

#### 条目内容

SDMQ 是一个深度为 `SDMQ_DEPTH` 的队列, 每个条目主要存储 SDTLB 未命中的 PA 以及附属的一些相关信息

表: SDMQ 条目的字段 (控制类):

| 字段 | 位宽 | 说明 |
| --- | --- | --- |
| valid | 1 | 条目有效位 |
| flushed | 1 | 条目被软件置无效位 (刷新) |
| pw_start | 1 | 该条目已分配给 SDPWU 开始过 Page Walk |
| pw_finish | 1 | 该条目的 Page Walk 已结束 |
| pw_finish_hit | 1 | PTE 结果是否被当前条目命中 |

表: SDMQ 条目的字段 (数据类):

| 字段 | 说明 |
| --- | --- |
| req_pa | 未命中请求的 PA |
| req_id | 未命中请求的 req_id |
| pw_err | Page Walk 异常时带回的错误位, 位域同 `sdmq_rsp_err` |
| pw_pa_base | 用于拼装 SLMD |
| pw_eid | 用于拼装 SLMD |
| pw_token_id | 用于拼装 SLMD |
| pw_token_value | 用于拼装 SLMD |
| pw_s_pfn | 用于拼装 SLMD |

#### 年龄矩阵

年龄矩阵的大小为 `SDMQ_DEPTH × SDMQ_DEPTH`, 记录 SDMQ 中每个条目的年龄关系, `age_matrix[i][j] = 1` 表示 SDMQ 中第 i 个条目比第 j 个条目更年轻 (与 `age_matrix_find_oldest` 的口径一致)

装填 SDMQ 条目时, 按照写入条目的顺序, 设置各个条目的年龄关系, 先写入的条目比后写入的条目更老

注: SDMQ 乱序弹出其中的条目 (后写入的条目可能先被弹出), 所以不能使用传统队列的读写指针控制 MISS 请求的输出, 所以这里用年龄矩阵来记录 SDMQ 中每个条目的年龄关系, 较老的条目优先输出, 即使后写入的条目先被弹出后又被装填, 该条目也是最年轻的

注: 如果 2 个 Miss 请求同拍装填 SDMQ 条目, 那么装填到条目号比较大的那个请求更年轻

#### 装填条目

当 SDTLB 未命中时, 向 SDMQ 装填条目:

1. 将 SDMQ 条目的 valid 置为 1
2. 将 SDMQ 条目非 valid 的控制类字段均置为 0
3. 将该请求的 req_pa 和 req_id 也一并写入 SDMQ

装填在本拍写入, 下一拍生效; 可断言装填当拍该条目仍处于无效状态

SDMQ 可以悬挂多个请求, 但这些 Miss 请求**不做**装填条目时的相关性判断. "同一时刻在途的 id 必须唯一, 响应按 id 乱序返回, 上游按 id 匹配", 所以即使 PA[46:30] 完全相同, 它们的 id 也必然不同. 因此**不能把多个请求合并成同一个 SDMQ 条目**

SDMQ 将满时同时拉低两路请求接口的 ready 信号, 不再接受任何新的请求; 因此断言装填有效时, 一定存在空闲的 SDMQ 条目

由于 SDTLB 有 2 个 CAM 接口, SDMQ 可以同拍接收 2 条请求的条目装填, 所以 "SDMQ 将满" 指的是 SDMQ 里还剩 0 或 1 个空闲条目; 也就是说 SDMQ 的有效深度是 `SDMQ_DEPTH-1`

空闲条目数量与反压上游示例:

- 当 SDMQ 还剩 2 个空闲条目, 此时 2 个 CAM 请求接口的 ready 信号还是处于高电平. 若此时 2 个请求同时装填 SDMQ, 则 SDMQ 会被写满, 即还剩 0 个空闲条目. 2 个 CAM 请求接口的 ready 信号此时应该拉低反压上游请求, 直到 SDMQ 弹出 2 个条目后才恢复 ready 高电平
- 当 SDMQ 还剩 2 个空闲条目, 此时 2 个 CAM 请求接口的 ready 信号还是处于高电平. 若此时 1 个 CAM 请求接口装填 SDMQ, 则 SDMQ 还能剩下 1 个空闲条目. 为避免之后 2 个请求同时装填 SDMQ 而导致 SDMQ 溢出, 2 个 CAM 请求接口的 ready 信号此时**提前**拉低反压上游请求, 直到 SDMQ 弹出 1 个条目后才恢复 ready 高电平

注: 与 Core 内 DTB 不同, Core 内 DTBMQ (DTB_MISS_QUEUE) 如果只有 1 个空闲条目, 则将空闲条目分配给流水线 A 上的请求, 流水线 B 上的请求做 "DTBMQ 满" 的冲突处理; SDecoder 的 2 个 CAM 请求接口是机会均等的, 应该不会出现优先把空闲条目分配给某一路请求的情况, 所以 SDMQ 将满但未满时提前拉低 ready

#### 置无效条目

在置无效请求的当拍, 对 SDMQ 的条目进行置无效. 置无效不修改 SDMQ 条目的 valid 字段, 而是修改 SDMQ 条目的 flushed 字段

置无效操作的优先级 (同拍时): [TODO] 待再考虑考虑

1. "置无效" 只把已存在的有效条目标记为 flushed
2. "装填" 只作用于 `!valid` 的条目, 装填不受同拍置无效影响. 装填条目的下一拍, 该条目的 valid 置为 1, 被装填条目的其余控制类字段均置为 0
3. "弹出" 只作用于 `valid` 的条目, 弹出不受同拍置无效影响. 弹出当拍 SDMQ 送出的条目仍为有效条目, 下一拍 SDMQ 把该条目的 valid 置为 0

注: 事实上 "装填" 和 "弹出" 断言不会同拍有效, 因为断言装填只作用于无效条目, 断言弹出只作用于有效条目, 所以断言对同一条目, 不存在同拍同时进行装填和弹出的情况, 但代码里保留 "装填 > 弹出" 的优先级关系

注: SDMQ 条目只有 PA 信息, 所以 `SDecoder_IS` 类置无效时不知道该 PA 最终命中的是内存中的段表还是页表 (要等 Page Walk 完成时才知道), 而 Page Walk 期间完全也可能来多个置无效请求, SDMQ 又不可能存下所有置无效请求携带的 `inv_sel` 的值. 所以所有 `inv_sel` 都按照 32GB 的段空间来置无效

#### 弹出条目

从 SDMQ 中挑选最老的条目弹出, 候选条目需同时满足:

- `valid = 1`
- `page_walk_busy = 0`, 即该条目没有在途在做 Page Walk
- 满足以下任一
  - `pw_finish_hit = 1` (已命中 PTE)
  - `flushed = 1` (被软件置无效)
  - `pw_finish = 1` (Page Walk 已结束)

等价表达式: `valid & !page_walk_busy & (pw_finish_hit | flushed | page_walk_done)`

- `page_walk_idle = !pw_start & !pw_finish`
- `page_walk_busy =  pw_start & !pw_finish`
- `page_walk_done =  pw_start &  pw_finish`

注: 断言不可能出现 `valid == 1` 且 `pw_start == 0` 时, `pw_finish == 1` 的情况

注: 当 `page_walk_busy` 为 1 时, 即使 `pw_finish_hit` 或 `flushed` 也不参与弹出

注: 可能因为 Page Walk 出错的原因, 条目内容是 "pw_finish_hit = 0, flushed = 0, pw_finish = 1"

弹出指 SDMQ 与 SLMD_CALC_SDMQ 之间使用 `sdmq_pop_valid` / `sdmq_pop_ready` 握手

SDMQ 与 SLMD_CALC_SDMQ 握手当拍, SLMD_CALC_SDMQ 用 SDMQ 送出的条目组合拼装出 SLMD, 并用 FF 寄存该 SLMD; 这样响应接口上 valid 为 1 期间荷载可以保持不变

弹出条目的响应形式:

1. `pw_finish_hit = 1`: 返回正常的 SLMD
2. `pw_finish = 1 且 pw_finish_hit = 0`: 返回异常响应, `sdmq_rsp_err` 此时应附带该条目的 `pw_err`
3. `flushed = 1`: 返回无效响应, 置起 `sdmq_rsp_flushed`; 此时不需要 `sdmq_rsp_err`
4. 一条条目同时满足多个条件时, 优先级为 `pw_finish_hit` > `flushed` > `pw_finish`

#### 发起 Page Walk

从 SDMQ 中挑选最老的条目发起 Page Walk, 候选条目需同时满足:

- `valid = 1`
- `page_walk_busy = 0`, 即该条目没有在途在做 Page Walk
- `pw_finish_hit = 0`, 即该条目还没有被有效的 PTE 命中
- `flushed = 0`, 即该条目没有被软件置无效
- `pw_finish = 0`, 即该条目还没有做过 Page Walk

等价表达式: `valid & !page_walk_busy & !pw_finish_hit & !flushed & !pw_finish`

发起指 SDMQ 与 SDPWU_CTRL 之间的 `pw_start_valid` / `pw_start_ready` 握手, 由 SDPWU_CTRL 主动发起: 有空闲 SDPWU 时 SDPWU_CTRL 拉高 `pw_start_valid`, SDMQ 用 Age Selector 当拍组合选出候选里最老的一个, 有候选就拉高 `pw_start_ready`, 握手完成后由 SDPWU_CTRL 仲裁一个空闲 SDPWU 发起 Page Walk

SDMQ 与 SDPWU_CTRL 握手当拍, SDMQ 送出选中的条目 (`pa` + one-hot 的 `sdmq_start_vector`), 且握手当拍把该条目的 `pw_start` 字段置为 1 (下一拍生效); Page Walk 完成时 SDPWU 把同一个 `sdmq_start_vector` 原样带回, SDMQ 据此定位发起条目

注: 由 PWU 主动发起, 选中是握手当拍的组合结果, 不存在 "valid 拉高后要保持选中条目不变" 的要求; 没有握手时 (`pw_start_ready = 0`) 边带信息不算数, SDPWU_CTRL 不能据此记账

注: 发起 Page Walk 与弹出条目的候选条件互斥: 前者要求 `!pw_finish_hit & !flushed & !pw_finish`, 后者要求 `pw_finish_hit | flushed | pw_finish`, 所以同一个条目不会同时被发起 Page Walk 和弹出

#### Page Walk 结束

`pw_finish_valid` & `pw_finish_ready` 握手当拍只接收 PTE, 条目的 `pw_finish` / `pw_finish_hit` / `pw_*` 数据不在握手当拍写, 而是等 `sdmq_pw_finish_ctrl` 处理完 (中间可能先装填 SDTLB, 见下一节) 之后, 用 1 拍 `pw_finish_mark_en` 统一标记:

1. 按边带里的 `sdmq_start_vector` 找到发起本次 Page Walk 的条目, 置起它的 `pw_finish`
2. 如果 PTE 合法: 用 PTE 覆盖的映射范围与 SDMQ 中剩余条目做 CAM 比较, 命中的条目标记 `pw_finish_hit`, 并写入拼装 SLMD 需要的数据 (`pw_pa_base` / `pw_eid` / `pw_token_id` / `pw_token_value` / `pw_s_pfn`); 发起本次 Page Walk 的条目自身也必然命中
3. 如果 PTE 非法: 不标记 `pw_finish_hit`, 把边带信息中的错误位写进发起条目的 `pw_err`

注: 握手拍把边带锁存成 `pw_finish_mark_item`, 后面的装填和 `pw_finish_mark_en` 都用锁存值 (SDPWU 只保证握手完成前边带不变, 握手之后可能已经换成另一笔 PTE)

注: SDMQ 忙时可以把 `pw_finish_ready` 拉低 (握手之后到处理完成之前一直是 0), 此时边带信息不生效, 条目状态也不更新; 被选中的 SDPWU 在 `FINISH` 状态等握手

注: 一次 Page Walk 得到的 PTE 可以服务多个 SDMQ 条目, 一次 Page Walk 可能把多个 SDMQ 条目标记为 `pw_finish_hit`

注: 这里不清 SDMQ 的 `pw_start` 字段, 它只在条目被重新装填 (`valid` 0→1) 时由 "装填条目" 一并清 0, 详见 "条目内容" 的字段说明

#### 装填 SDTLB

装填不在 PTE 握手掌拍做. 握手只接收 PTE, 之后由 `sdmq_pw_finish_ctrl` 串行处理 (Page Walk 是极小概率事件, 不追求吞吐), 这段时间 `pw_finish_ready` 保持 0:

1. 判定这次 PTE 是否需要装填
2. 需要装填就拉高 `fill_sdtlb_valid` + `fill_sdtlb_item`, 与 `fill_sdtlb_ready` 握手
3. 等 1 拍, 让握手拍可能还在途的 miss 申请落进 SDMQ 条目 (装填的 T+0/T+1/T+2 禁止查表, 之后不会再产生新的 miss)
4. 发 1 拍 `pw_finish_mark_en` 标记条目 (见上一节)

装填判定的对象是边带 `sdmq_start_vector` 指出的发起条目; 判定在发 `fill_sdtlb_valid` 那一拍现场做, 尤其 `flushed` 要现场读 —— 握手之后到装填之前可能来 flush, 把结论存下来就会把旧映射写进 SDTLB

表: 装填判定拍发起条目的字段取值

| 字段 | 取值 | 说明 |
| --- | --- | --- |
| valid | 1 | Page Walk 在途期间不能弹出该条目 |
| pw_start | 1 | 发起时置 1, 只有重新装填该条目才清 |
| pw_finish | 0 | `pw_finish_mark_en` 还没发, 这次 Page Walk 还没标记 |
| pw_finish_hit | 0/1 | 之前别的 Page Walk 的 PTE 可能覆盖过这个 PA |
| flushed | 0/1 | Page Walk 期间或之后软件可能做置无效操作 |

装填 SDTLB 条件:

- 本次 PTE 合法
- `pw_finish_hit = 0`
- `flushed = 0`

等价表达式: `!illegal & !pw_finish_hit & !flushed`

表: 发起条目的 pw_finish_hit / flushed 组合

| pw_finish_hit | flushed | 装填 SDTLB | 该条目的响应 |
| --- | --- | --- | --- |
| 0 | 0 | 用本次 PTE 装填 | 正常 SLMD |
| 1 | 0 | 不装填 (已被别的 PTE 覆盖并装填过) | 正常 SLMD, 用先写入的 `pte_hit_*` 拼装 |
| 0 | 1 | 不装填 | `sdmq_rsp_flushed` |
| 1 | 1 | 不装填 | `sdmq_rsp_flushed` (优先级 `flushed` > `pw_finish_hit`) |


注: `pw_finish_hit = 1` 时不装填是为了避免重复装填: 同一个 PA 范围可能被多次 Page Walk 覆盖 (例如 2 个 Miss 请求的 PA 落在同一个段内, 但各自发起了一次 Page Walk), 先完成的那次已经装填过 SDTLB, 后完成的那次不再装填

注: 判据里的 `pw_finish_hit` 是 `pw_finish_mark_en` 标记之前的值; 装填排在 `pw_finish_mark_en` 之前, 所以它天然还是旧值

注: 不装填时也照样发 1 拍 `pw_finish_mark_en`, 否则发起条目的 `pw_finish` 置不起来, 条目永远弹不出

注: 装填的具体内容见 SDTLB 的 "装填条目" 章节

**关于 flush 操作的高优先级说明**

- 假设 Page Walk 的结果把所有 SDMQ 条目都置为 pw_finish_hit, 但因为 SLMD 响应接口一次只能响应一个数据, 所以需要多拍才能把 SDMQ 的条目删完, 在这几拍恰好发生了 flush 操作, 则会出现 pw_finish_hit 和 flushed 均为 1 的情况
- 因为flushed的语意是把这个范围的旧映射清掉, 极端情况软件发起flush全部SDTLB的操作, 但很久之后才布表完成, 此时如果 SDTLB 还残留了旧的映射关系, 则 CAM 请求则会命中旧的映射关系, 依然乐观认为 SDTLB 的值和 Memory 中的 Page Table 是一致的, 这就会导致错误的结果
- 诚然 flush 无脑高优先级显得简单粗暴, 因为确实可能发生把不该刷的 SDMQ 条目给刷了, 但这么做代价有限, 无非之后 CAM 请求又得去做一下 Page Walk 罢了

**警告: SDecoder_IS 类的 flush 刷新有问题, 因为压根不能判断 SDMQ 里命中的是段还是页, 如果命中是段, 就很可能把旧的段信息写到 SDTLB 里 !!! 建议无论 SDecoder_IS 还是 SDecoder_IA, SDMQ 里标记为 flushed 的条目都不回填到 SDTLB 里, 至于对外输出的 flushed 标志与响应, 则还需要再讨论.**

**解决方案: 无论是段式还是页式, 都按段式 (32GB) 进行刷新**

### SDTLB

#### 微结构

SDTLB 的主要功能是缓存 PA 到 SLMD 的映射, 命中时输出对应 TLB 条目的 Data

```mermaid
flowchart LR
    REQ(["查表请求 (PA)"]) --> TAG["SDTLB_TAG"]
    TAG --> HIT["hit_vector<br/>(onehot0)"]
    HIT --> DATA["SDTLB_DATA"]
    DATA --> OUT["命中条目的 Data"]
    FILL(["SDMQ 回填"]) --> TAG
    FILL --> DATA
    INV(["软件置无效"]) --> TAG
    classDef iface fill:#e1f5fe,stroke:#0288d1,color:#01579b
    class REQ,FILL,INV iface
```

图: SDTLB 的内部结构

表: SDTLB 的功能概述

| 功能 | 说明 |
| --- | --- |
| 条目数 | 128 |
| 映射覆盖范围 | 1GB 到 32GB |
| 组织结构 | 全相联 (CAM + FF + Latch) |
| 查表 | 2 个 CAM 并行读端口 |
| 写入 | 只允许硬件装填 |
| 清除 | 由刷新接口置无效 |

注: SDTLB 条目除 Valid 用 FF 外, 其余字段都用 Latch. Latch 被同拍读写时行为未知, 因此写 Latch 的那一拍不能查表: TAG 在 T+2 写, 该拍由 Sdecoder 顶层拉低所有请求端 ready 信号反压所有查表请求; DATA 在 T+3 写, 那拍可以和查表同拍 (见 "装填时序" 的约束表).

注: 装填是 4 拍流水 (T+0 选装填条目号, T+1 发起写 TAG, T+2 写 SDTLB_TAG, T+3 写 SDTLB_DATA), 与置无效的仲裁按流水窗口判断: 流水期间针对该装填地址的置无效会让本次装填作废 (`Valid` 不被置起), 详见 "装填条目" 一节

注: 虽然 Page Table 是 "一级表段式代换 (范围 1GB 到 32GB), 二级表页式代换 (固定 1GB)", 但是 SDTLB 段式和页式统一按 "段" 处理, 把 1GB 页看作长度为 1 的段, 页和段都用 `PA_Base` / `PA_Up` 的范围表示, 不设额外的粒度位

#### 条目内容

表: SDTLB 条目的字段

| 字段组 | 字段 | 位宽 | 存储 | 说明 |
| --- | --- | --- | --- | --- |
| Tag | `PA_Base[47:30]` | 18 | Latch | 段/页基址, 1GB 对界 |
| Tag | `PA_Up[34:30]` | 5 | Latch | 段/页上界 (含), 1GB 对界 |
| Tag | `Valid` | 1 | FF | 条目有效位 |
| Data | `EID[10:0]` | 11 | Latch | Entity 标识 |
| Data | `TokenID[10:0]` | 11 | Latch | 查找上下文使用 |
| Data | `TokenValue[9:0]` | 10 | Latch | 凭据校验使用 |
| Data | `S_PFN[52:30]` | 23 | Latch | SLA 基址, 1GB 对界 |

注: 页式条目 `SDTLB.Tag.PA_Up[34:30] = SDTLB.Tag.PA_Base[34:30]`
注: 段式条目 `SDTLB.Tag.PA_Up[34:30] = PTE.L1.SEG_BASE[34:30] + PTE.L1.SEG_LEN[34:30]`

#### 访问条目 (查表)

命中条件:

1. `Valid == 1`
2. `PA[47:35] == PA_Base[47:35]`
3. `PA_Base[34:30] <= PA[34:30] <= PA_Up`

128 个 Tag 并行比较, 得到 onehot0 的 `hit_vector`; 正常情况下最多命中一个 SDTLB 条目, 多命中时数据未定义 

查表是 3 拍流水 (时序见 [sdtlb_cam_req.json5](wavedrom_render/sdtlb/sdtlb_cam_req.json5)):

表: 查表流水

| 拍 | 阶段 | 动作 |
| --- | --- | --- |
| T+0 | 请求拍 | 128 个 Tag 并行比较 (组合), 得到 `camN_hit_vector` / `camN_hit` |
| T+1 | 打一拍 | `hit_vector` / `hit` / `req_en` / `req_pa` / `req_id` 打拍; 用打拍后的 `hit_vector` 组合选出 **Tag 字段**; 组合出未命中请求 |
| T+2 | 再打一拍 | `hit_vector` / `req_en` / `req_pa` / `req_id` / Tag 再打拍; 用打拍后的 `hit_vector` 组合选出 **Data 字段**, 并组合出 `camN_hit` |
| T+3 | 输出 | `hit` / Tag / Data / `req_en` / `req_pa` / `req_id` 一起打拍, 作为响应输出 (`camN_hit_id` 即 `req_id`) |

- 所以**响应比请求晚 3 拍**: 请求拍发起, 3 拍后 `camN_hit` 给出命中结果和 Tag / Data;
- `req_en` / `req_pa` / `req_id` 跟着流水一路打到 T+3, 和响应同拍, 供响应侧拼装使用 (SDTLB 自己不消费);
- 未命中请求 `camN_miss_en` / `camN_miss_pa` / `camN_miss_id` 在 **st1** 就发出 (比命中响应早 2 拍), `PA` / `id` 原样转发请求拍那笔, 让 SDMQ 能早点开始 Page Walk; 只有"有请求且没命中"才发;
- 命中响应 `camN_hit` / `camN_hit_tag_item` / `camN_hit_data_item` / `camN_hit_id` 在 st3 一起给出, `id` 和响应同拍, 响应侧不用自己再对齐;
- Tag 的选出放在 st1、Data 的选出放在 st2, 是为了让 Data 那一次 `onehot0_mux` 独占一拍 (128 路 CAM 比较 + 128 路 Data 选择放不进同一拍);
- Tag 字段在 st2 再打一拍, 只是为了和 Data 在 st3 对齐输出

命中后的 SLA 计算:

```text
SLA[52:30] = S_PFN[52:30] + (PA[34:30] - PA_Base[34:30])
SLA[29:0]  = PA[29:0]
```

#### 装填条目

SDTLB 只允许硬件回填, 软件不可写入

- 如果 Page Walk 命中段式映射 (一级表条目有效且落在段内), 则回填到 SDTLB 条目的 Tag 字段为
  - `PA_Base = {PA[47:35], SEG_BASE[34:30]}`
  - `PA_Up = SEG_BASE + SEG_LEN`
- 如果 Page Walk 命中页式映射 (二级表条目有效), 则回填到 SDTLB 条目的 Tag 字段为
  - `PA_Base = PA[47:30]`
  - `PA_Up = PA[34:30]`
- 装填 SDTLB 条目时, SDTLB 条目的其他字段直接取 PTE 的对应字段 (`EID / TokenID / TokenValue / S_PFN`)

只有无异常的 PTE 才会回填 SDTLB

#### 装填流水

支持拍拍背靠背装填 SDTLB

表: 装填流水

| 拍 | 概述 |
| --- | --- |
| T+0 | 选装填目标 |
| T+1 | 发起写 TAG 的请求 |
| T+2 | 发起写 DATA 的请求, 执行写 TAG |
| T+3 | 执行写 DATA |

**"T+0" 拍说明**:

- 由 `tlb_fill_pointer` 模块生成的组合逻辑 onehot 信号 `fill_en_vector` 当拍有效

**"T+1" 拍说明**:

- 由 `fill_en_vector` 信号生成的 `fill_en_vector_st1` 信号当拍有效
- 使用 `fill_en_vector_st1` 装填 SDTLB 的 TAG (下一拍装填生效)

**"T+2" 拍说明**:

- 由 `fill_en_vector_st1` 信号生成的 `fill_en_vector_st2` 信号当拍有效
- 使用 `fill_en_vector_st2` 装填 SDTLB 的 DATA (下一拍装填生效)
- 当拍进行实际的装填 SDTLB 中 TAG 的行为, 此时 `tag_valid` 已经为 1, 且前半拍进行 Latch 的写入

**"T+3" 拍说明**:

- 当拍进行实际的装填 SDTLB 中 DATA 的行为

#### 装填指针

1. 当 SDTLB 有空闲条目时, 则优先装填数据到 SDTLB 的空闲条目中; 若有多条空闲条目, 则优先装填最低位的空闲条目
2. 当 SDTLB 没有空闲条目时, 将装填数据填入到**伪随机**选择的 SDTLB 条目中, SDTLB 不设多级结构, 被淘汰的条目将被完全丢弃, 如果后续存在条目需要用到这条条目, 则只能通过 Page Walk 重新装填

注: 空闲集合以选目标那一拍 (T+0) 的 `Valid` 为准, 并且要把"下一拍要写 TAG 的那个条目"算作占用 —— 它对应 `fill_en_vector_st1` (TAG 侧 `icg` 的前一级使能), 在 T+0 这一拍它还没置 `Valid`, 不排除的话连续两笔会选中同一个条目 (后一笔覆盖前一笔, 丢一次装填); 选目标那一拍发生的置无效要下一拍才对空闲集合可见.

注: 正常态下 SDTLB 里不会出现两条覆盖同一地址的有效条目 —— 同一个 PA 只会发一次装填请求, 且软件改页表前先失效. 因此 `inv_sel` 最多命中一个条目 (`a_inv_sel_onehot0` 断言). 多命中属于异常状态, 由 `tlb_multi_hit` 上报 (暂未实现).

注: 早期开发阶段先用 "轮转 $onehot() 指针" 代替

#### 装填 & 查表

正在装填的当拍是一定不允许查表的, 根源于 Latch 的器件特性 (端口冲突).

"在途装填" 与 "查表" 冲突有多种处理方法

1. 查表的时候 CAM 所有在途装填, 如果发现 "查表" 请求命中 "在途装填", 则取消这次查表, 当拍指令打回进行指令重试 (核心内做法)
2. 查表的时候 CAM 所有在途装填, 如果有 N 个在途装填, 则与 SDTLB 的 CAM 结果拼成 "SDTLB_ENTRIES + N" 个 CAM 结果 (即把待装填的条目视为已装填的条目)
3. 装填请求的当拍, 以及后 N 拍在途装填期间, 都禁止查表 (实现最简单)

最终选择了方案 3 (为简化设计): 允许上游拍拍背靠背发起装填请求, 但每一个装填请求的当拍 (T+0), 以及装填请求的后 2 拍 (T+1, T+2), 都禁止继续查表

表: 装填与查表冲突

| 装填流水 | 是否允许查表 | 说明 |
| --- | --- | --- |
| T+0 | 禁止 | 避免查表命中在途装填 |
| T+1 | 禁止 | 避免查表命中在途装填 |
| T+2 | 禁止 | 正在装填 SDTLB TAG (Latch), 当拍查表结果不可信 |
| T+3 | 禁止 (允许) | 正在装填 SDTLB DATA (Latch) |

注: T+3 拍虽然经过分析可以知道是**允许**查表的, 但为了简化和分析的便利, 让 T+0 到 T+3 都统称为 `fill_busy`, T+3 拍实际上也禁止查表

#### 装填 & 置无效

如果是 `SDecoder_IS` 类型的置无效, 因为也要对 SDTLB 中的 Latch 单元做组合逻辑 match, 所以实际对 `sdtlb_tag_item` 进行置无效的当拍, 禁止正在进行装填

基本原则: 置无效无条件优先 (置无效 > 装填 > 查表)

当装填与置无效冲突时, 也是有多种处理方法

1. 置无效仅发生一拍
   1. "置无效" 实际发生的当拍 (比 SDIOR 上接收到 "置无效" 请求要晚 N 拍), 
   2. "置无效" 与 "在途装填" 冲突时, 所有 "在途装填" 均丢弃 (无论)
2. 置无效持续多拍
   1. 置无效期间 (`inv_busy` 那 3 拍), 禁止发起新的装填
   2. 置无效的最后 1 拍, 才实际进行置无效 (此时只需要处理 `sdtlb_tag_item` 的 tag_valid 即可)
   3. 因为生效被推迟到第 3 拍, 所以"接受当拍及之前"发起的装填都已经落地 (valid 在装填的 T+2 沿置起, TAG 在 T+2 写, DATA 在 T+3 写), 顺序天然是 "装填先落、置无效后清", 不需要再显式等待在途装填

目前 SDTLB 的处理方法是:

1. 2 拍流水进行置无效
   1. T0 拍从 SDIOR 获得置无效请求 `inv_en`
   2. T1 拍使用 `inv_en_st1` 对 SDTLB 进行置无效
   3. 允许流水进行置无效, 当发生连续 `N` 拍的置无效时, 实际置无效的时长为 `N+1` 拍
2. 置无效期间禁止新的装填
   1. T0 拍从 SDIOR 获得置无效请求 `inv_en` 的当拍, `fill_ready` 拉低
   2. `fill_ready` 会持续拉低共 `N+1` 拍
3. 不执行置无效期间所有的 "在途装填 (inflight-fill)"
   1. 无论是那种类型的置无效, 置无效期间, 所有在途装填都不装填 (为了避免 "装填" 和 "置无效" 同拍读写 Latch 的冲突)
   2. 经分析, 事实上只有 `T-1` 拍的在途装填被丢弃

#### 查表 & 置无效

前文已经提到装填期间 (多拍) 无法进行查表, 即 "查表" 有效时一定不在装填, 所以 "查表" 与 "置无效" 的冲突仅在 "置无效" 有效的当拍

涉及的模块仅 `sdtlb_tag_item` 这一个, 因为 "置无效" 对于 SDTLB 而言只是使用时序逻辑将 `tag_valid` 信号给拉低, 所以实际上 "查表" 与 "置无效" 没有冲突

如果 "查表" 与 "置无效" 同拍发生, 因为 "置无效" 在下一拍才能拉低 `tag_valid`, 所以本拍还是条目有效的来

> **WARN**: 可能有点违反 "置无效无条件优先" 的基本原则, 但胜在不用为查表的 "命中" 逻辑增加更多组合逻辑级数, 可能有利于时序收敛

## 接口信号

### 请求接口 (CAM)

表: 请求接口信号 (CAM)

| 信号 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- |
| `camN_req_valid` | I | 1 | / |
| `camN_req_ready` | O | 1 | / |
| `camN_req_pa` | I | `PA_WIDTH` | / |
| `camN_req_id` | I | `REQ_ID_WIDTH` | / |

注 1: 共有 2 组请求接口 (CAM), N 可取 [0, 1], 分别对应 SDTLB 的两组输入接口 (cam0 / cam1)

### 响应接口 (CAM)

表: 响应接口信号 (CAM)

| 信号 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- |
| `camN_rsp_valid` | O | 1 | / |
| `camN_rsp_ready` | I | 1 | / |
| `camN_rsp_id` | O | `REQ_ID_WIDTH` | / |
| `camN_rsp_eid` | O | `EID_WIDTH` | / |
| `camN_rsp_token_id` | O | `TOKEN_ID_WIDTH` | / |
| `camN_rsp_token_value` | O | `TOKEN_VALUE_WIDTH` | / |
| `camN_rsp_sla` | O | `SLA_WIDTH` | / |
| `camN_rsp_err` | O | `CAM_RSP_ERR_WIDTH` | / |

注 1: 共有 2 组响应接口 (CAM), N 可取 [0, 1], 分别对应 SDTLB 两组输入接口 (cam0 / cam1) 的响应

表: `camN_rsp_err` 位域含义

| 名称 | 位域 | 说明 |
| --- | --- | --- |
| `tlb_multi_hit` | [0] | CAM 命中多条 SDTLB 条目 |

注: 当软件修改了 Page Table 但未对 SDTLB 做刷新, 可能会出现 SDTLB 中存在多个条目命中同一个 PA 的情况, 即 CAM 命中 SDTLB 的条目不唯一

### 响应接口 (SDMQ)

表: 响应接口信号 (SDMQ)

| 信号 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- |
| `sdmq_rsp_valid` | O | 1 | / |
| `sdmq_rsp_ready` | I | 1 | / |
| `sdmq_rsp_id` | O | `REQ_ID_WIDTH` | / |
| `sdmq_rsp_eid` | O | `EID_WIDTH` | / |
| `sdmq_rsp_token_id` | O | `TOKEN_ID_WIDTH` | / |
| `sdmq_rsp_token_value` | O | `TOKEN_VALUE_WIDTH` | / |
| `sdmq_rsp_sla` | O | `SLA_WIDTH` | / |
| `sdmq_rsp_err` | O | `SDMQ_RSP_ERR_WIDTH` | / |
| `sdmq_rsp_flushed` | O | 1 | 条目被软件置无效 (刷新), 本次返回无效响应 |

表: `sdmq_rsp_err` 位域含义

| 名称 | 位域 | 说明 |
| --- | --- | --- |
| `pw_ctrl_err` | [4] | page walk 发生控制错 |
| `pw_data_ecc_err` | [3] | page walk 发生数据 ECC 多错 (multi-ecc error) |
| `pw_oob_access` | [2] | page walk out-of-bounds access, 页表地址越界 |
| `pw_pte_malformed` | [1] | page walk 返回的 PTE 字段取值非法 |
| `pw_pte_page_fault` | [0] | 缺页异常, PTE 未建立 (Valid = 0) |

注: pw_oob_access 包含了 "1 级表地址越界" 和 "2 级表地址越界"

注: `pw_pte_page_fault` 指缺页异常, 即 PTE 未建立 (Valid = 0); `pw_pte_malformed` 指 PTE 字段取值非法

### 访存接口 (Page Walk)

访存接口的 "读地址通道" 和 "读数据通道分离"

表: 访存接口 (读地址通道)

| 信号 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- |
| `pw_mem_raddr_id` | O | `PW_ID_WIDTH` | / |
| `pw_mem_raddr` | O | `PA_WIDTH` | / |
| `pw_mem_raddr_valid` | O | 1 | / |
| `pw_mem_raddr_ready` | I | 1 | / |

表: 访存接口 (读数据通道)

| 信号 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- |
| `pw_mem_rdata` | I | `PW_RDATA_WIDTH` | / |
| `pw_mem_rdata_id` | I | `PW_ID_WIDTH` | / |
| `pw_mem_rdata_valid` | I | 1 | / |
| `pw_mem_rdata_ready` | O | 1 | / |
| `pw_mem_rdata_err` | I | `PW_RDATA_ERR_WIDTH` | / |

表: `pw_mem_rdata_err` 位域含义

| 名称 | 位域 | 说明 |
| --- | --- | --- |
| `pw_ctrl_err` | [2] | page walk 发生控制错 |
| `pw_data_ecc_err` | [1] | page walk 发生数据 ECC 多错 (multi-ecc error) |
| `pw_oob_access` | [0] | page walk out-of-bounds access, 页表地址越界 |

### 寄存器配置接口

表: 寄存器配置接口信号

| 信号 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- |
| `ior_en` | I | 1 | 寄存器访问使能 |
| `ior_write` | I | 1 | 1: 写; 0: 读 |
| `ior_waddr` | I | `IOR_ADDR_WIDTH` | 写地址 |
| `ior_wdata` | I | `SDIOR_DATA_WIDTH` | 写数据 |
| `ior_raddr` | I | `IOR_ADDR_WIDTH` | 读地址 |
| `ior_rdata` | O | `SDIOR_DATA_WIDTH` | 读数据 |

注: `ior_en = 1` 且 `ior_write = 0` 时为读, 当拍 `ior_rdata` 有效
注: `ior_en = 1` 且 `ior_write = 1` 时为写, 当拍取 `ior_wdata`, 下一拍实际写入
注: `ior_en = 0` 时不做访问, `ior_rdata` 无意义

### 异常统计接口

异常统计信号不是寄存器配置接口的一部分, 但异常统计寄存器位于 SDIOR 内, 异常发生的下一拍, SDIOR 的异常统计寄存器对应位被置 1, 并直通到 SDecoder 顶层输出

表: 异常统计接口

| 信号 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- |
| `pw_ctrl_err` | O | 1 | page walk 发生控制错 |
| `pw_data_ecc_err` | O | 1 | page walk 发生数据 ECC 多错 (multi-ecc error) |
| `pw_oob_access` | O | 1 | page walk out-of-bounds access, 页表地址越界 |
| `pw_pte_malformed` | O | 1 | page walk 返回的 PTE 字段取值非法 |
| `pw_pte_page_fault` | O | 1 | 缺页异常, PTE 未建立 (Valid = 0) |
| `tlb_multi_hit` | O | 1 | CAM 命中 SDTLB 的条目不唯一 |

异常寄存器为 `SDecoder_ES`, 可以通过软件读出, 也可以由软件清除 (W1C)

## 可配置的寄存器

### 寄存器列表

表: 寄存器列表

| 序号 | 名字 | 说明 |
| --- | --- | --- |
| 0 | `SDecoder_IA` | Invalid All, 软件刷新, 刷新 (置无效) 所有 SDecoder 条目 |
| 1 | `SDecoder_IS` | Invalid Selected, 软件刷新, 置无效指定的 SDecoder 条目 |
| 2 | `SDecoder_PTBR` | Page Table Base Register, 一级表基地址 |
| 3 | `SDecoder_ES` | Exception Summary, 异常统计寄存器 |
| 4 | `SDecoder_Perf_CTL` | Performance Control, 性能统计控制寄存器 |
| 5 | `SDecoder_SDTLB_AccessCnt` | SDTLB Access Count, SDTLB 访问计数寄存器 |
| 6 | `SDecoder_SDTLB_HitCnt` | SDTLB Hit Count, SDTLB 命中计数寄存器 |
| 7 | `SDecoder_SDT_L1_AccessCnt` | SDTLB Level 1 Access Count, 一级表访问计数寄存器 |
| 8 | `SDecoder_SDT_L2_AccessCnt` | SDTLB Level 2 Access Count, 二级表访问计数寄存器 |

#### 寄存器描述

##### SDecoder_IA

写该寄存器 (无论写入的值是多少) 都会刷新 (置无效) 所有 SDecoder 条目
该寄存器不存储数据, 读回 0

表: SDecoder_IA 的位域

| name | size | lsb_pos | access | volatile | reset | has_reset |
| --- | --- | --- | --- | --- | --- | --- |
| TRIGGER | 64 | 0 | WO | 1 | 0 | 1 |

##### SDecoder_IS

写该寄存器时, 按照写入的 PA 地址对 SDecoder 中匹配的条目进行刷新
该寄存器存储数据, 读回 `INV_SEL_PA` 的原值

表: SDecoder_IS 的位域

| name | size | lsb_pos | access | volatile | reset | has_reset |
| --- | --- | --- | --- | --- | --- | --- |
| INV_SEL_PA[47:30] | 18 | 0 | RW | 0 | 0 | 1 |

##### SDecoder_PTBR

SDecoder 一级代换表基地址, 指定 SDecoder 一级表在主存 (本地的 DDR/HBM) 中的基地址

表: SDecoder_PTBR 的位域

| name | size | lsb_pos | access | volatile | reset | has_reset |
| --- | --- | --- | --- | --- | --- |
| SDT_L1_BASE[47:4] | 44 | 4 | RW | 0 | 0 | 1 |

<!-- 其他之后写 -->

## 未完成项

1. 缺接口信号典型时序图 (待 RTL 定稿后回填): 用 wavedrom_render 生成, 不贴在 markdown 正文里, 生成 svg 转 visio-vsdx 后粘贴到 word 里
2. 缺校验位章节: "ECC 校验" 或 "奇偶校验", 待讨论
3. 缺预取机制: 待讨论
4. 寄存器描述不完备, 目前只描述了关键功能寄存器, 其他的寄存器可能变动, 先不写在详细设计方案
5. SDTLB 的装填时序需要随代码的完善而补充
