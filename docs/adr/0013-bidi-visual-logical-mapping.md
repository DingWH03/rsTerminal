# ADR-0013: 终端 BiDi 行布局与视觉/逻辑坐标统一映射

- 状态：Accepted
- 日期：2027-01-01
- 相关代码：`crates/rsterm-terminal/src/screen/bidi.rs`、`crates/rsterm-terminal/src/frame.rs`、`flutter/rust/src/api/types.rs`、`crates/rsterm-server/src/wire.rs`、`flutter/lib/src/features/terminal/terminal_surface*.dart`

## 背景

1.3.10 的 RTL 支持只覆盖了两端：Rust 为光标计算视觉列，Flutter 对含 RTL 的行使用整行 `TextPainter` 自行重排。鼠标命中、选区高亮、矩形选区、搜索高亮、链接点击/下划线和复制范围仍把视觉列当逻辑列使用；当一行同时包含 RTL 文本、数字、ASCII、宽字符和多套样式时，Rust 与 Flutter 对顺序与命中位置没有统一定义。终端网格本身是逻辑缓冲区，复制文本必须保持逻辑语义；但用户看到和点击的是视觉布局。

## 决策

将“行内 BiDi 布局”作为 Rust 终端的唯一事实源，并作为可选帧投影传给 Flutter：

- `rsterm-terminal` 在 `screen/bidi.rs` 计算 `BidiRowLayout`：
  - 以单元格主字符序列运行 `unicode-bidi`（基础方向 LTR），得到视觉顺序的 level runs；
  - 输出 `visual_to_logical`（每个视觉列对应的逻辑起始列，宽字符两列映射到同一逻辑单元）和按视觉顺序排列的 `runs`（逻辑起始列、列数、视觉起始列、BiDi level）；
  - 无 RTL 内容时返回 `None`，保持现有单行快速路径与零帧开销；
  - 光标视觉列由同一布局计算，避免两套算法漂移。
- 帧协议新增仅对含 RTL 的可见行出现的 `bidiRows`：
  `TerminalBidiRowData { row, visual_to_logical, runs }`。原生 FRB、Web 紧凑帧与生成 codec 同步字段。
- Flutter 只消费 Rust 的布局：
  - 绘制按 `runs` 的视觉顺序与 level 方向逐段整形（保留样式切分），不再对整行自行推断重排；
  - 鼠标/触摸命中先把视觉列映射为逻辑列，用于选区、词选、链接命中与 IME 锚点；鼠标上报模式仍使用原始视觉网格坐标；
  - 选区、矩形选区、搜索高亮和链接下划线通过 `visual_to_logical` 把逻辑范围映射为视觉矩形；
  - 复制/搜索/Rust `selectionText` 继续以逻辑缓冲区为准，保持文本语义稳定。
- 宽字符与字素簇以单元格为最小映射单位；集合/整形细节仍由 Flutter 字体引擎处理。滚动缓冲行同样在进入帧时生成布局。

## 后果

### 正面

- 显示顺序、光标、鼠标命中、选区高亮和链接命中共享一套映射，混合 RTL/数字/ASCII/多 style 行不再出现位置错位。
- 复制结果保持逻辑顺序；没有 RTL 的行不增加帧数据。
- Web 与原生使用同一布局数据，不复制 BiDi 算法。

### 代价/风险

- 每帧对有 RTL 的可见行做一次 Unicode BiDi 计算并传输映射；行缓存复用布局，仅行内容变化时重算。
- 布局以每格一个代表字符运行，不拆分字素簇；组合音标或极复杂 BiDi 隔离序列的镜像/整形细节仍依赖 Flutter 字体引擎。
- 选区语义为逻辑选区（高亮视觉上可能不连续），矩形选区也以转换后的逻辑列提取，符合终端复制语义但与普通文本框的视觉矩形不完全相同。

### 缓解

- 行缓存保存布局结果；非 RTL 行零开销。
- 对宽字符、混合样式、RTL+数字/ASCII 增加 Rust/Flutter 回归测试。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| Flutter 自行按 TextPainter 位置逆推映射 | Dart 端与 Rust 光标/复制算法分叉，Web/原生难一致，难以覆盖宽字符与多段样式 |
| 在 Rust 端把所有行都重排为视觉单元格 | 破坏终端逻辑缓冲/复制/应用语义，改动面过大 |
| 只映射光标 | 鼠标与选区仍错位，无法满足本轮目标 |

## 验证

- 自动测试：Rust 行布局映射（纯 LTR、纯 RTL、混合数字/ASCII/宽字符/样式）、帧投影、Web 紧凑帧解码；Flutter 命中/高亮映射单测与终端表面回归测试。
- 手工/跨平台待验证项：真实桌面/Web 下阿拉伯语/希伯来语应用、字体整形与 IME 候选窗体验；不改变未实测平台结论。
