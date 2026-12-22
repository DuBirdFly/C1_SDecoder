# sv 编写规范

本文件是 Verilog / SystemVerilog 的编写约定, 从 [`CONTRIBUTING.md`](../CONTRIBUTING.md) 抽出.

## 编译与冒烟

改动 Verilog / SystemVerilog 后, 在**仓库根目录**跑一遍编译与冒烟:

```bash
make -C simulation_agent all
```

仿真流程 (变量 / 目标 / 判定口径 / 产物与波形) 见 [`simulation/README.md`](../simulation/README.md).

## 代码风格

### 文件名

- 文件名与 `module/interface/package/class` 名一致
- package 以 `_pkg.svh` 结尾
- interface 以 `_if` 结尾
- module 推荐全小写, 下划线式 (不强制)
- `*.svh` 文件以 `ifndef` 宏保护 (避免多次 `include` 导致的重复定义)
  - rtl 里通常 `*.svh` 使用 `include` 导入
  - testbench 里 `*.svh` 可以 `include` 导入, 也可以在 filelist 里导入, 但**已被前面段处理过的
    `*.svh` 除外** (见下一条)
  - `*-undef.svh` 不使用 `include` 导入, 人工约束 `*-undef.svh` 只能在 filelist 的对应段末尾导入
  - 段末的 `*-undef.svh` 会把该段用到的 `ifndef` 守卫一并清掉 (含 `*_pkg.svh` 的守卫, 参照
    Synopsys 的口径: 段末把宏状态清干净). 因此**已被前面段处理过的 `*.svh` 不允许在后续段再
    `include`**, 后续段用 `import <pkg>::*;` 使用其中的 package —— 再 `include` 会在同一个
    编译单元里重复定义, 报 `Error-[SV-PPD] Package previously declared`

### 文件内命名

- 类型名 (如类, 结构体, 枚举)：单个大写字母开头
- 变量名：小写字母开头
- 参数与宏: 全大写字母, 下划线式
- 方向前缀按信号类别取 (不用 `wr_*` / `rd_*`):
  - 查表请求: `req_*`;命中读出的数据: `hit_*`;装填: `fill_*`;置无效 (刷新): `flush_*`
- 多词命名
  - 类: 大驼峰式 (PascalCase)
  - 对象: 小驼峰式 (camelCase)
  - 结构体/枚举: 大写字母开头, 下划线式
  - 其他: 小写字母开头, 下划线式
- 多条目位向量统一用 `_vector` 结尾 (如 `tag_valid_vector` / `occupy_vector` / `fill_en_vector`), 表示"每条目一位的位向量", **强度 (0 位 / 1 位 / 多位) 不保证**:
  - 名字描述**允许的取值集合**, 不写正常态的期望: 例如 `camN_hit_vector` 在多命中异常态下可以是多位, 所以不叫 `hit_onehot0`; 强度会随设计演进变化, 写进名字会连坐改名
  - 强度写在两处: 声明处的注释写清允许的取值 (如 "无请求时全 0, 有请求时严格 one-hot"), 正常态的收紧写进断言 (`$onehot` / `$onehot0`)
  - 只有"结构上恒为 one-hot 的状态"才把强度写进名字 (如轮转指针 `shift_onehot`), 和 `sdecoder_mux_onehot0` 这类按结构命名的模块口径一致

### 缩进与大括号

- `begin` 放在语句同一行的末尾，而不是另起一行
- `else` 另起一行, 与 `if` 对齐

例子

```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        r <= '0;
    end
    else if (valid) begin
        r <= i;
    end
end
```

### 跨行括号

函数 / 宏 / 系统调用的参数列表一行放不下、需要跨行时, 不写成"参数跟左括号右侧对齐"的形式, 改成:

- 参数一行一个, 缩进比语句起始缩进多 4 个空格;
- 右括号单独占一行, 与语句起始列对齐.

例子 (`SdiorScb.sv` 里的写法):

```systemverilog
`uvm_error(
  "SCB_PTBR",
  $sformatf("PTBR read 0x%0h, expected 0x%0h", tr.rdata[PA_WIDTH-1:0], ptbr_exp)
)
```

能一行放下的就不要为了对齐而换行.

注: 模块例化的端口连接列表不适用这一条, 仍按现有写法按列对齐 (`.port_name (sig_name ),`).

### 复位

控制寄存器尽量使用带复位的 `always_ff`, 数据通路的寄存器尽量使用不带复位的 `always_ff`.

### 其他代码风格要求

- `rtl/` 下的设计代码**禁用 function / task** (不去挑战 EDA 工具)
- `testbench/` 下的验证代码可以不受限使用 Verilog / SystemVerilog 新语法特性
- `parameter` / `localparam` 不显式写类型和位宽, 使用默认的 `int unsigned`, 如 `parameter ITEM_DEPTH = 8` (不写 `parameter int unsigned ITEM_DEPTH = 8`)
  - `testbench/` 中需要保留位宽或结构体类型的常量, 用 `const` 声明, 不写成带类型的 `localparam`
- `virtual interface` 使用 `_vif` 结尾
- 普通 `for` 循环的变量用 `int i/j/k`, `generative for` 的变量用 `genvar_i/j/k`
