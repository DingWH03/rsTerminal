# rsTerminal 性能目标与基准

本文记录性能设计目标、已有测量方法与当前基线。正式基准流水线仍在 `R4-11` 计划中；新增性能改动应同时提供可复现的测量命令与前后对比，避免把一次性本机数据当成长期承诺。

## 1. 性能目标

| 领域 | 目标 |
|------|------|
| 终端帧 | 单个终端输出/滚动只失效自身帧；metrics/无关偏好不触发帧重算与 Web 推送；Web 多客户端共享预序列化帧，避免逐客户端深拷贝与逐 cell 对象分配；输出/状态到达推送唤醒 UI，输入走独立路由表；会话 worker 发布不可变帧快照，重复取帧无会话锁，行级缓存只重投影变化行，自动着色分词在会话锁外完成 |
| 编辑器 | 大文件分页加载、只挂载可视窗口；单键编辑只扫描受影响行/片段；批量编辑一次提交，搜索与高亮在 Rust 后台线程池执行且队列有界可合并 |
| 文件管理 | 大目录/网格预览有界批处理并限制并发（本地 6/远端 2 预算，单批最多 12 路径）；重文件 I/O 与 SFTP 操作不占全局 Engine 锁 |
| Web 服务端 | keep-alive 复用连接，长轮询按数据域唤醒，tick 线程由 Engine 事件立即唤醒、超时兜底，空闲不忙轮询；Web 桥接复用单个 HTTP client；静态资源流式 Range 发送不整文件读入内存 |
| 启动与交互 | 启动异常尽早显示错误而非无窗口驻留；会话切换/侧栏/任务切换器动画在减少动画设置下跳过 |
| 锁域隔离 | Catalog（配置/凭据/持久化）、`RuntimeState` 元数据、`JobStore`/`MonitorStore`/`PromptStore` 与每会话 `SessionSlot`/会话级帧快照使用独立锁；配置写盘不等待 tick/会话，取帧同 revision 直接读快照；多脏终端通过持久 worker 池并行推进并按会话顺序合并；唤醒携带脏会话，空闲终端跳过输出解析/主题对齐；SSH 连接运行时隔离共享 SFTP/转发任务 |
| 资源上限 | 终端解析缓冲区、打开/传输任务（全局并发打开上限 8）、编辑修改监视检查（并发 8）、长轮询、连接数与后台线程有明确上限或可配置限制，取消/失败路径清理临时资源；本地目录复制暂存失败清理 |

## 2. 已有基线记录

> 以下为开发机/CI 记录，仅用于回归趋势参考，不是固定硬件承诺。

- **终端帧 Web 编码/解码**（1.3.3）：80x200 终端帧 debug 记录约 20.5ms 服务端预序列化，约 464 KiB；Dart VM 列式解码约 1.4–1.9ms（后续 Flutter 测试记录在 1.9–3.5ms 波动）。
- **大文本编辑器增量指标**（1.3.3–1.3.7）：512 KiB 页面单键编辑扫描约 136 code units / 约 173µs（1.3.3 本地 Dart VM 记录）；1.3.7 恢复 2 MiB 分页并修复超长行被切成 16 KiB 极小页，单键编辑仍只扫描受影响行片段；正式 200 MiB/跨端基准待纳入流水线（`R4-11`）。
- **终端帧缓存/失效**（1.3.2–1.3.3）：`ENGINE-TERMINAL-01`–`05` 验证帧复用、metrics 不失效、无关偏好不失效、Profile 只影响相关会话。
- **Android 构建/启动**（1.3.4–1.3.6）：CI 每次构建 debug APK 并校验内容；Release 产物由 Linux/Windows/Web 运行时冒烟脚本覆盖（详见 [testing.md](testing.md)）。
- **Engine 深化优化**（1.3.6 开发线）：`ENGINE-PERF-01` 记录 4 个脏终端并行 tick 耗时快照（本地 debug 构建约 66 ms）；1.3.7 增加 `ENGINE-PERF-02` 有界自动着色大输出耗时快照（本地 debug 构建 200 行日志约 42 ms）；`ENGINE-TERMINAL-11` 验证已发布帧快照读取不等待会话锁；`ENGINE-TERMINAL-12` 验证单行变化时其他行复用；`dirty_auto_rows_tokenize_from_snapshot_and_apply` / `dirty_auto_jobs_tokenize_scrollback_rows_without_sync_flush` 验证自动着色快照、滚动缓冲锁外任务与过期/重试语义；`row_cache_invalidates_when_osc_palette_override_changes` 验证 OSC 4 调色板变化使行缓存失效；`ENGINE-LOCK-03` 验证元数据存储独立于 Runtime 锁；SSH runtime 与首块零复制通过全量回归与编译检查。
- **页面与拖拽兼容**（1.3.7 开发线）：文本分页恢复 2 MiB（超长行 256 KiB 安全切分），避免长行文件页面过小；Windows 向外拖出补充 `Shell IDList Array`/`Preferred DropEffect`，远端普通文件优先以虚拟文件流直写目标路径（不先完整落临时副本）；1.3.8 起默认 1 MiB 分块并按流持久复用 SFTP 文件句柄，避免每 256 KiB 重新 open/seek/探测及丢弃底层预读造成带宽浪费；不能直写的场景保留临时目录回退并绑定来源会话生命周期，仅在关闭来源会话时清理（页面切换不清理；目标复制尚未完成时关闭来源会话会中断复制）。
- **资源预算**（1.3.7 开发线）：自动着色按每会话每 tick 最多 128 个视觉行分批；长折行逻辑行按段分页并在后续 tick 从记录的位置续传，避免整行快照绕过预算，超出通过 backlog 立即续帧；`FrameRowCache` 对超过 128 × 1024 投影单元格的超大视图禁用缓存；`dirty_auto_jobs_respect_per_tick_row_budget` 与 `row_cache_is_bounded_for_very_large_grids` 覆盖边界语义。
- **输入快路径与资源上限**（1.3.8）：`send_bytes`/`send_text`/鼠标/滚轮通过独立 `InputRoute` 与原子协议快照投递，不等待会话锁；`scroll` 在会话锁被 tick 占用时排队到原子槽并在下一次取帧/tick 应用（`ENGINE-TERMINAL-16/17`）。编辑外部修改检查改为后台线程并将并发限制为 8，文件打开任务全局并发上限为 8 且无进展 3 分钟超时回收（有进度不会超时），完成结果按完成时间保留 5 分钟供 UI 取用，外部打开文件探测移出会话锁；SFTP 上传/下载/读写仅保留单请求超时，Web 请求体读取改为空闲超时，慢速持续有进度的传输不会被固定总时长截断；本地目录复制失败不留下目标半成品（`failed_directory_copy_cleans_staging_and_destination`）。
- **交互延迟与锁边界**（1.3.6 开发线）：`FLUTTER-WAKE-01` 验证唤醒即时 tick 与在途 tick 合并；`ENGINE-TERMINAL-INPUT-01` 验证 Runtime 锁被持有时 `send_bytes` 仍可直接投递连接；`ENGINE-LOCK-02` 验证 Catalog 保存不等待 Runtime 锁；`ENGINE-TERMINAL-07` 验证大输出按预算分批并触发续帧；`ENGINE-TERMINAL-08`/`09`/`10` 验证会话锁独立、多脏终端并行 tick 与忙会话不阻塞其他终端；`tick_pool_runs_jobs_concurrently` 验证持久 worker 池任务重叠执行；`ENGINE-FILES-05` 验证本地目录枚举异步提交；`FLUTTER-FRAME-01` 验证异步取帧合并在途刷新；`engine_wake_interrupts_tick_wait` 验证 Web tick 可被 Engine 事件打断等待；暂未形成固定 release 延迟基准。

- **终端内存治理基线**（1.3.11 开发线，本地 release 构建）：`scripts/bench-memory.sh` 中 `bench_eight_session_histories` 的 8 × 5000 行（80 列 dense）结果为 40000 行保留、`scrollback_bytes` 87,840,000、`accounted_bytes` 87,840,000、进程 RSS 约 109.1 MB、一次 tick 约 62.5 ms；`long_wrapped_history_scroll_and_search_smoke` 在 debug 下测得滚动帧约 1.45 ms、搜索约 6.32 ms（数据规模 300 行长折行），仅作趋势参考。以“设置 → 关于 → 内存诊断”与实际 RSS 为准，不同平台/构建/硬件会变化。

- **整链路性能复检改进**（1.3.12）：输出-only tick 不再置 `sessions_changed`（`output_only_tick_does_not_rebuild_session_metadata`）；终端搜索按行复用缓冲、KMP 逐行匹配并仅在命中时生成预览，Flutter 输入 180ms 防抖；`FrameRowCache` 以绝对虚拟行号为键，滚动/追加历史行仍复用未变行且命中不再克隆行（`row_cache_reuses_rows_when_output_scrolls_scrollback`）；逻辑行缓存视觉段起点，长折行追加增量计算，滚动行物化与自动着色按段定位/分页（`dirty_auto_jobs_paginate_very_long_wrapped_scrollback_lines`）；OSC UTF-8 校验改为增量扫描。目录筛选预编译一次 `NameMatcher` 并预计算排序键，本地/SFTP 初始排序使用缓存键；SFTP `/etc/passwd`/`group` 按连接缓存，目录结果在调用线程映射并由 `JoinSet` 管理后台任务。编辑器批量编辑原地提交并增量维护行数/最大列缓存，保存时锁外执行磁盘/SFTP I/O，搜索高亮只扫描请求范围（`incremental_text_edits_track_longest_line_and_highlight_ranges`）；虚拟大文件文本改为分段存储，单键编辑不再复制整页，换行变化增量更新折行指标（`editor_virtual_text_test.dart` 随机比对）；文件传输进度走轻量投影，不递增目录帧 revision（`transfer_progress_does_not_bump_listing_frame_revision`）。Web 终端帧与慢投影在全局缓存锁外构建/预编码，慢投影各客户端共享 `Arc<RawValue>`，空 open-jobs 跳过多余序列化；Flutter 任务切换器未打开时跳过同步/重建，终端单元格度量按配置缓存，侧栏非终端会话停止轮询文件 Revision，编辑器空闲兜底轮询降频。

- **极短行洪泛回归**（1.3.12）：`ENGINE-PERF-04` 用 64 KiB `y\n` 突发模拟 `yes`，修复前首次 tick 约 6.6 秒（滚动缓冲前缀索引线性搬移与脏队列扫描），修复后 release 首次 tick 约 11 ms、debug 约 84 ms，后续 5 个 tick 约 0.6 ms（release）；滚动历史仍严格保持配置的 5000 行。

## 3. 测量与回归方法

- 优先使用现有引擎集成测试（`flutter/rust/src/api/engine/integration_tests/`）和 Flutter 测试（`flutter/test/`）中的确定性断言；性能断言需明确数据规模、平台和测量口径。
- Web 帧编码/解码测量可用 `flutter/test/terminal_frame_wire_test.dart` 与测试命令；大文件编辑指标可用 `flutter/test/editor_page_metrics_test.dart`。
- 新增热点改动应说明：基准场景、算法/数据结构变化、内存/分配或锁持有变化、最坏情况边界；禁止仅凭单次 `debug` 数字声称生产性能。
- 内存/历史/长折行专项可运行 `scripts/bench-memory.sh`（Rust debug smoke + release 8×5000 基准；若环境有 `flutter` 还会运行 Flutter 内存缓存测试）。“设置 → 关于 → 内存诊断”可查看当前窗口各域估算、预算进度和会话排名。
- 后续计划：将 `scripts/bench-memory.sh` 的 release 基准纳入 CI 趋势记录、补充锁等待/帧延迟指标、Windows/Android 运行时验证、覆盖率与 fuzz 基准（见 [roadmap.md](roadmap.md) `R4-11`/`R4-9`）。

## 4. 已知瓶颈与待办

- 终端/编辑器 Web 帧的逐客户端传输与深拷贝残余、Web 连接线程模型与长轮询资源、高亮/工作队列合并与取消时序、SFTP 并发与续传路径、数据库写放大与锁内重 I/O 均在 [roadmap.md](roadmap.md) 中跟踪。
- 已评估但本轮保持现状：`TickPool` 继续使用 2–4 个有界 worker（不凭无基准数据扩大线程数）；终端监视条保持每秒 1 次活动会话读数（单页面同步读取，开销低，切换会话已同步预取避免闪烁）；后续以真机/Release 基准再决定是否调整。
- 性能相关架构约束见 [架构专题](architecture.md)（终端/连接/编辑器/Web/内存/运行时）与相关 ADR（编辑器、Web、传输）。
