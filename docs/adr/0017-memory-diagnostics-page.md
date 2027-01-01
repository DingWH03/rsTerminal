# ADR-0017: 结构化内存诊断 DTO 与设置页

- 状态：Accepted
- 日期：2027-01-01
- 相关代码：`flutter/rust/src/api/types.rs`、`flutter/rust/src/api/engine/memory.rs`、`crates/rsterm-connection/src/lib.rs`、`crates/rsterm-terminal/src/frame.rs`、`crates/rsterm-server/src/{state,rpc}.rs`、`flutter/lib/src/features/settings/tabs/memory.dart`、`flutter/lib/src/app/client_memory_stats.dart`

## 背景

内存治理落地后，占用分布在 Rust Engine（滚动历史、图像、行/帧缓存、文件列表、编辑器页与搜索缓存、连接输入队列）、Web 服务端投影缓存与 Flutter 客户端缓存（图像像素、字形排版、任务切换器帧）多个进程/运行时域。原 `memory_report` 只是 Rust 侧单行字符串，既不覆盖 Web/Flutter/连接域名，也不能在设置中展示或按会话排序；同时大目录文件面板的“全量 + 筛选列表”保留两份 `FileEntry` 克隆，放大字符串内存。

## 决策

1. **结构化快照**：新增 `MemoryDiagnosticsData` / `MemorySessionData` DTO，由 `Engine::memory_diagnostics()` 汇总：
   - 进程 RSS：Linux/Android 读取 `/proc/self/status` 的 `VmRSS`，其他平台标记为不可用而非伪造数值。
   - 终端：所有活动/非活动端口的滚动行数与估算字节、图像存储字节与 Engine 全局图像预算、行/帧缓存单元格与估算字节、发布/缓存帧计数。
   - 文件与编辑器：目录列表条目与字节、路径自动补全缓存、打开文档/页数、页面内容与搜索匹配缓存字节。
   - 连接：每次连接共享有界队列的容量、通道排队事件/字节与 `ConnectionHandle` 溢出暂存；队列统计由包装 sender/receiver 的原子计数维护，诊断读取不消费队列。
   - 会话明细按估算占用降序排列，供设置页定位热点。
2. **Web 服务端合并**：Web RPC `memoryDiagnostics` 调用同一 Engine 快照，并在服务端锁内附加预序列化帧缓存条目/字节/预算、会话/文件/监视投影条目数、客户端游标与文本事件计数；帧缓存字节计入总估算。原生 FRB 使用异步 offload 方法 `memoryDiagnosticsAsync`，Web 桥通过生成的 JSON codec 解码同一 DTO。
3. **设置二级页面**：设置对话框支持从根页签进入二级页面（头部返回按钮，窄屏隐藏底部页签栏，切换根页签会退出二级页）。主窗口的“关于”页提供“内存诊断”入口进入该二级页（独立编辑器进程不展示），展示概览、终端、文件/编辑器、连接、Web 缓存（可用时）、客户端 UI 缓存与按会话排序明细；支持手动刷新。所有字节按人类可读单位显示，并明确标注估算值与 RSS 的差异。Flutter 侧缓存通过轻量 `ClientMemoryDiagnostics` 静态计数器汇总。
4. **目录列表去重**：`FilePaneState` 与 `RemotePane` 只保留规范 `all_entries` 与 `visible_indices: Vec<usize>`，排序/筛选输出索引；投影 DTO 与操作通过 `visible_entries()` 读取，避免大目录二次克隆名称/权限/所有者字符串。诊断页计入规范列表和索引容量。
5. **性能与测量补齐**：新增长折行历史滚动/搜索 smoke 基准、8 会话 × 5000 行的 release 手动基准与 `scripts/bench-memory.sh`；测试覆盖结构化 DTO、目录索引、客户端缓存计数与 Web 合并。编辑器继续不收紧内存限制，冷历史压缩/磁盘缓存不在本轮启用。

## 后果

- 用户可在设置内实时看到各域估算、预算进度与会话排名，用于判断历史、图像、文件/编辑器缓存或连接积压来源。
- 诊断值与实际 RSS 仍有差异（运行时/字体/图形/分配器碎片未计入），且进程 RSS 在非 Linux/Android 平台不可用；页面与文档明确说明，不将其宣称为硬上限。
- Web `memoryDiagnostics` 额外遍历会话与投影缓存，按需调用而非轮询热路径；默认设置页手动刷新。
- 目录菜单/排序/过滤行为保持不变，内存中不再保存第二份条目字符串；文件操作使用可见视图索引，与旧行为一致。

## 验证

- Rust：`memory_diagnostics_reports_structured_engine_domains`、`entry_indices_filter_and_sort_without_cloning_entries`、`bounded_connection_queue_applies_backpressure_without_dropping`（含队列快照断言）、`memory_diagnostics_rpc_includes_web_cache_projection`、`long_wrapped_history_scroll_and_search_smoke`、`bench_eight_session_histories`（脚本手动 release）。
- Flutter：`memory diagnostics opens as an About subpage and returns`、`memory diagnostics DTO preserves 64-bit counters and session rows`、`terminal glyph layout cache stays bounded and clears on unmount`（客户端字符/任务切换器计数断言）。
- 手工/后续：真实慢消费者与多浏览器长跑、Windows/macOS/Android 真机 RSS 观测，以及冷历史压缩原型评估。
