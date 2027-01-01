# ADR-0016: 内存治理基础（滚动缓冲按需物化、字节预算与背压）

- 状态：Accepted
- 日期：2027-01-01
- 相关代码：`crates/rsterm-terminal/src/screen.rs`、`crates/rsterm-terminal/src/screen/{budget,images,layout}.rs`、`crates/rsterm-terminal/src/screen/bidi.rs`、`crates/rsterm-session-core/src/terminal.rs`、`flutter/rust/src/api/engine/{terminal,sessions}.rs`、`crates/rsterm-server/src/{state,rpc,wire,main}.rs`、`crates/rsterm-connection/src/{lib,local,ssh,serial,ble,pty_burst}.rs`、`flutter/lib/src/features/terminal/{terminal_lru_cache,terminal_surface_widgets}.dart`、`flutter/lib/src/app/shell/task_switcher.dart`

## 背景

终端的逻辑滚动缓冲与视觉展开缓冲同时保存整份单元格，默认 5000 行在 80 列下每会话可达十几 MiB 且多会话线性放大；每个终端的帧缓存、行投影缓存、Web 序列化帧、Flutter 字形 `TextPainter` 缓存、任务切换器帧快照以及连接线程到 Engine 的队列缺少统一的字节预算和背压。图像已有内容去重和字节/像素预算，但其余内存域没有统一治理，且大量输出下连接队列可能无界增长。

## 决策

1. **先消除重复，再设预算**：
   - 滚动缓冲只保留逻辑行（`LogicalLine`）与 `visual_starts` 前缀行号/计数；视觉行改为按需通过 `layout_logical_segment_at` 物化（返回拥有所有权的行），不再持久保存第二份全量 `visual_cache`。
   - 滚动缓冲增加每屏字节上限（默认 8 MiB）与 Engine 全局共享字节预算（默认 96 MiB，`ByteBudget` lease 记账）；超出时从最旧逻辑行淘汰并同步清理对应图像放置/脏任务。行数上限（Profile `scrollback_lines`）仍保留，二者谁先触发谁生效。
   - 隐藏终端在 `frame_wanted` 过期后清理发布帧、内部 `frame_cache` 与 `FrameRowCache`，再次显示时按需重建。
2. **Web 与连接侧有界**：
   - Web 服务端帧缓存按编码后的 JSON 字节记账（默认 32 MiB，LRU 淘汰，经 `webPoll` 访问更新时间戳；保留至少一个帧避免单帧超过硬上限时无法交付），会话移除/刷新时扣减字节。
   - 连接线程到 Engine 的输出通道改为有界 `sync_channel`（64 个事件），读取线程在 UI/tick 落后时自然阻塞形成背压而不丢终端字节；PTY 单次 burst 上限 256 KiB；SSH 内部 SFTP/输出桥接改用有界 Tokio channel（`blocking_send`）。
3. **Flutter 侧有界与按需**：
   - 终端图像继续使用全局解码像素预算；在途解码预留/取消/会话切换统一释放（含 token 防止旧解码误用新会话预算）。
   - 字形 `TextPainter` 缓存改为带权重的 LRU（最大 1024 项/约 1M 权重），字体切换时清理；不再使用 4096 项无权重静态表。
   - 任务切换器关闭时释放全部会话的完整 `TerminalFrame`/`FileManagerFrame`，仅在打开时按需加载；不再常驻所有会话的整帧。
4. **可观测性**：`Engine::memory_report` 输出终端数、滚动缓冲字节、图像字节、行/帧缓存单元格数、发布帧数以及全局滚动/图像预算使用量；`ByteBudget` 提供 `used_bytes`/`limit_bytes`。
5. **刻意不做低内存限制的域**：
   - 文本编辑器维持高上限与交互性能优先，不收紧单文件/页/搜索/高亮预算；后续仅按用户实际性能问题优化，不用内存预算换卡顿。
   - 冷历史压缩（LZ4/Zstd 分块）和可选磁盘溢写本轮只保留方案，不在默认热路径启用；将在基准证明收益且不增加搜索/滚动延迟后再评估。

## 后果

### 正面

- 滚动缓冲不再双份保存单元格；典型多会话滚动历史显著降低；字节预算防止单屏/全局历史无限增长。
- 隐藏终端、关闭的任务切换器和 Web 帧缓存不再常驻整帧/整网格；大量输出时上游读取被自然限速而非内存无限膨胀。
- 常用终端滚动/输入/帧热路径仍不压缩、不落盘，保持响应性。

### 代价/风险

- 滚动缓冲视觉行按需从逻辑行布局，长折行滚动/搜索/选择时产生短暂物化开销与临时分配；测试与基准需确认典型场景可接受，必要时后续增加有界行缓存而不是恢复全量缓存。
- 全局滚动预算被其他会话占满时，新会话可能无法保留该行历史（当前屏幕仍正常显示）；后续可按会话公平分配/跨屏淘汰改进。
- 连接队列背压会在极慢消费者场景下阻塞读取线程（进而阻塞远端/PTY 输出），这是有意的内存上限换行为，需确保关闭/取消仍能解除阻塞。
- Web 帧缓存 LRU 淘汰后需下次刷新重新编码，极端大量会话切换可能增加 CPU 编码；默认 32 MiB 与按会话活跃窗口预计不触发常态抖动。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 一开始就全局压缩滚动缓冲 | 热路径解压增加输入/滚动延迟，且未先消除视觉缓存重复与无界缓存 |
| 把热滚动缓冲直接放磁盘/映射文件 | I/O 抖动与隐私/清理复杂，违背低延迟目标 |
| 为编辑器设置更低内存上限 | 用户明确要求编辑器优先体验；分页/增量路径已有自身限制 |
| 只调低行数上限 | 对不同列宽/输出密度不公平，不能约束缓存、Web 帧与连接队列 |

## 验证

- Rust UT/IT：滚动缓冲按需物化后的文本/reflow/搜索/自动着色/图像行为回归；`scrollback_byte_budget_evicts_oldest_history`、`shared_scrollback_budget_caps_total_bytes_across_screens`、`terminal_sessions_and_ports_share_engine_image_budget`（同时断言 scrollback 共享）、`hidden_terminal_caches_are_released_after_frame_request_expires`、`memory_report_tracks_scrollback_images_and_hidden_caches`、`web_frame_cache_evicts_oldest_frames_over_byte_budget`、`bounded_connection_queue_applies_backpressure_without_dropping`。
- Flutter UT：`weighted LRU evicts least-recently-used and oversized entries`、`terminal glyph layout cache stays bounded and clears on unmount`、图像像素预算/缓存释放测试。
- 手工/后续：真实大输出慢消费者端到端压力、多会话 8×5000 行内存/延迟基准，以及冷历史压缩原型评估。
