# 终端与输入架构

本文描述终端解析/屏幕核心、帧投影与缓存、自动着色、搜索、图形与双向文字，以及 Flutter 终端表面。性能目标与基准见 [../performance.md](../performance.md)，内存预算见 [memory.md](memory.md)。

## 1. 终端核心（`rsterm-terminal`）

- `parser` 接收 PTY/SSH/串口/BLE 字节流并分发 VT 事件；OSC/DCS/APC 等缓冲区有大小上限，超限后消费序列并恢复 Ground；OSC 的 8 位 ST（`0x9C`）使用增量 UTF-8 边界校验，长合法前缀下重复 `0x9C` 不会反复扫描整个缓冲区。
- `screen` 保存可见单元格、主/备屏幕、滚动区、光标与属性、OSC 语义状态（标题/cwd/语义提示符/剪贴板/通知）、图像放置与内容寻址 `ImageStore`。
- 主屏幕滚动历史只保存逻辑行 `LogicalLine` 与 `visual_starts`/`visual_row_base` 索引，严格保留 Profile `scrollback_lines` 配置行数，不设历史字节上限；视觉行在帧投影/选择/搜索时按需物化。
- `LogicalLine` 为多视觉行长行维护可选段起点缓存（`cols`、`starts`、`end_col`）；追加软换行 continuation 时只扫描新增单元格并增量更新，重建视觉索引/改变列宽时刷新缓存。单段短行不分配段索引，控制内存开销。
- `scroll_back` 裁剪最旧逻辑行使用 `VecDeque` 与基址偏移，O(1) 更新视觉索引；`dirty_scrollback_ids` 使用 `BTreeSet`，逻辑行 ID 与顺序单调，ID 查找使用二分。自动着色长折行逻辑行按 tick 行预算分页，`dirty_scrollback_progress` 记录已处理单元格偏移，下个 tick 从同一位置续传，不在会话锁内生成整行全量快照。
- 自动着色规则在 `screen/auto_color.rs`：可见行/滚动逻辑行只有脏标记；tick 阶段在会话锁外对行快照分词（注释、字符串、数字、日志级别、括号/操作符等类别），再以行哈希与布局校验回填，冲突/重排时保留脏标记重试；备用屏幕跳过自动着色，关闭开关只清理待处理标记。
- 文本搜索由 `rsterm-session-core::view::selection_state` 提供字面量/正则匹配：按行复用 `String`/列宽元数据缓冲，字面量使用 KMP 并支持大小写折叠，正则使用字节→字符边界二分映射；仅命中时生成预览。Flutter 终端搜索栏对输入做 180ms 防抖，并用请求序号丢弃过期结果；搜索与复制仍按终端逻辑顺序。
- 双向文字：`screen/bidi.rs` 以单元格粒度运行 `unicode-bidi`，帧中为含 RTL 行提供视觉↔逻辑列映射和视觉顺序 level runs；光标、鼠标/触摸命中、选区/矩形选区、搜索/链接高亮与输入法锚点统一使用映射。
- 终端图形：解析 Sixel、Kitty graphics（含 PNG 分片与回复）与 iTerm2 `OSC 1337` 内联 PNG；内容寻址 `ImageStore` 去重，放置锚定屏幕单元格或滚动缓冲逻辑行/单元格，随滚动区、插入/删除行、清屏/擦除、备用屏幕与 resize reflow 移动/裁剪/清理；全局图像字节预算与 LRU 见 [memory.md](memory.md)。帧只携带放置与内容 id，不携带 PNG 字节。

## 2. 帧投影与缓存（`rsterm-terminal::frame`）

- `FrameRowCache` 以**绝对虚拟行号**（备用屏幕为行号）为键保存投影行，投影上下文包含行/列数、主题、覆盖色、调色板 epoch、字素表 epoch 等；滚动或追加滚动历史不会因视口起始偏移改变而清空未变化行。
- 命中行直接移动复用，不克隆 cells/links/BiDi；投影输出从缓存行构建扁平帧。单个视图超过 `128 × 1024` 个投影单元格时禁用行缓存，避免超大自定义网格常驻双份投影。
- 帧行包含每格最终 `fg`/`bg`（自动着色在 Rust 解析为最终色）、flags、字素 id/簇表、链接与纯文本 URL 识别、BiDi 行布局、图像放置、光标/鼠标/键盘模式、标题/cwd/通知/剪贴板序号与光标颜色。
- revision 只由影响帧的终端状态推进；metrics 等监控状态不推进帧 revision。隐藏终端在取帧活跃窗口过期后清理发布帧、帧缓存与行缓存，细节见 [memory.md](memory.md)。

## 3. 会话输入与 tick（Engine 侧）

- 终端连接通过有界事件队列进入 Engine；每个 tick 按字节/事件预算（64 KiB / 256 事件）排空输出，超出的数据保留顺序并立即唤醒下一次 tick。多会话通过持久 `TickPool`（2–4 worker）并行，结果按会话原顺序合并。
- tick 只对存在唤醒/脏标记的终端执行主题对齐、输出解析与自动着色；空闲终端跳过输出热路径。普通输出 tick 只更新帧/会话元数据缓存，只有 `SessionInfo` 实际变化才标记 `sessions_dirty` 并触发 Flutter 全应用列表重建。
- `RuntimeWake` 将连接/共享 SFTP 的 `RepaintNotifier` 事件合并为脏会话/idle 唤醒并通知 Flutter/Web 消费方；`InputRoute` 输入快路径直接投递连接发送者，不等待会话锁。
- 帧在脏 tick 的会话 worker 中构建并发布不可变 `Arc` 快照；重复读取同 revision 帧不获取会话锁。详情见 [runtime.md](runtime.md) 与 [memory.md](memory.md)。

## 4. Flutter 终端表面

- `TerminalSurface` 使用 `CustomPainter` 绘制网格；`terminal_surface_widgets.dart` 按自然字形比例居中/压缩 CJK，字形 `TextPainter` 使用加权 LRU（1024 项/1M 权重，字体切换清理）。`_CellMetrics` 按字体/字号/缩放/列宽/行距缓存，避免每帧重复布局测宽。
- 仅在有图像时执行图像同步/目标宽度计算；无图像且无残留状态时快速返回。图像按内容 id 缓存，受全局解码像素预算约束，无引用/切换/取消时释放。
- 终端取帧使用异步 `terminal_frame_async` 并合并 in-flight 请求；输入法通过 `TextInputClient` 接入，预输入浮层/候选窗按光标与窗口边缘定位，IME 未连接时不重复调度矩形更新。
- 输入编码由 `TerminalInputController` 统一处理物理键盘、虚拟键盘与 IME 文本/特殊键/修饰键；鼠标上报与本地选择/滚动由 `terminal_surface_gestures.dart` 分发。虚拟键盘保持纯 UI 层，通过 `onSpecialKey`/`onText` 交互；默认功能键布局并支持窄屏横向功能键条。
- 终端搜索快捷键为 `Ctrl+Shift+F` / 菜单，查找下一个/上一个为 `F3`/`Shift+F3`；翻页为 `Shift+PageUp/PageDown`。

## 5. 相关代码与测试

- Rust：`crates/rsterm-terminal/src/{parser.rs,screen/*,frame.rs}`、`crates/rsterm-session-core/src/view/selection_state.rs`、`crates/rsterm-engine/src/{input_route.rs,tick_pool.rs,runtime_wake.rs}`。
- Flutter：`flutter/lib/src/features/terminal/*`。
- 关键回归：`ENGINE-TERMINAL-*`、`ENGINE-PERF-*`、`row_cache_reuses_rows_when_output_scrolls_scrollback`、`dirty_auto_jobs_paginate_very_long_wrapped_scrollback_lines`、`output_only_tick_does_not_rebuild_session_metadata`，矩阵见 [../testing.md](../testing.md)。
