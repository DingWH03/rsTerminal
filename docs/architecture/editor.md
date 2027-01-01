# 编辑器架构

本文描述页式文本编辑器（Rust 工作副本 + Flutter 虚拟窗口）、高亮/搜索与独立编辑器 IPC。性能基线见 [../performance.md](../performance.md)，运行时锁域见 [runtime.md](runtime.md)。

## 1. Rust 页式工作副本

- `rsterm-session-core::TextEditInner` 持有完整文件内容，按 `TEXT_PAGE_BYTES = 2 MiB` 分页；超长行（>256 KiB）在字符边界切分避免不可断段落；单文件打开上限 200 MiB。每页保存 newline 计数、revision、高亮 handle、最大列/最大列行首缓存与搜索缓存。
- 打开文本返回第一页内容、页数、`editId` 与 `pageRevision`；Flutter 只按需取页。页面读取/编辑/搜索/高亮通过 Engine 方法暴露；编辑器快照与重连携带当前页 revision。
- 增量编辑 `filesTextApplyEdits`（单条 `filesTextApplyEdit` 为兼容封装）：在页锁内验证 `expectedRevision`，顺序原地应用 UTF-16 `start/end/replacement` 编辑，记录每个编辑的回滚片段，失败时逆序回滚保证原子性；成功时更新页 newline 计数、revision、搜索缓存失效与高亮 revision。每批编辑只递增一次 revision。
- 行数/最大列缓存按增量维护：只有编辑触及当前最长行或需要回退时才重新扫描整页；普通编辑只检查受影响行并以旧最大列/行首做 O(受影响行) 更新（`incremental_text_edits_track_longest_line_and_highlight_ranges` 覆盖最长行缩短/扩展与无变化编辑）。
- 保存 `filesTextSave` 在锁内拼接页文本快照与页 revision，释放编辑锁后执行本地原子写/SFTP 写与元数据读取，完成后短暂加锁更新 size/modified；若保存期间页 revision 变化则返回错误而不是把旧快照标记为已保存。冲突检查使用 `expected_size`/`expected_modified`/force。
- 搜索 `filesTextSearch` 支持字面量/正则、大小写、全词与单页/全部页；结果按紧凑 `TextSearchMatchSpan` 缓存（最多 20 万条前缀，超出后仅计数并在窗口中按需扫描），页编辑/重载使缓存失效；窗口结果行预览按匹配行缓存复用，避免每个匹配重新回扫长行。页内增量搜索高亮 `filesTextSearchHighlights` 把 UTF-16 范围换算为字节切片，只扫描请求窗口，返回相对于页面的 UTF-16 span。

## 2. 高亮（`rsterm-highlight`）

- `SyntaxProvider`/`SyntaxRegistry` 按文件名选择语言提供者，锁中毒可恢复；全局工作线程池限制 2–4 线程，任务带取消标记；每个页面复用同一工作槽替换旧任务，连续编辑/翻页不会堆积空队列入队。
- `HighlightHandle` 后台分词并按批发布 UTF-16 span 到只增缓存；provider panic 会被捕获并标记 complete，span 达上限返回 truncated；仅保留当前页高亮缓存，翻页/重载释放其它页 span（上限约 25 万 span）。
- 编辑器与终端共用 `SyntaxPalette` 深浅颜色经 bootstrap/IPC 下发；Flutter 只查询可见范围并用二分维护本地缓存，不执行分词。

## 3. Flutter 虚拟编辑器

- `TextEditorDocument` 负责页导航、搜索侧栏、状态栏与文本控制器；`>64 KiB` 页面进入虚拟模式（无论自动换行开关），只把当前滚动位置附近约 240 行挂载到 `TextField`，并可随滚动切换窗口；切换窗口清理局部撤销记录，逻辑选区/IME/全选/复制/剪切/保存仍覆盖完整页。
- 虚拟页面文本由 `EditorVirtualText` 分段存储：常规编辑拆分/替换命中块，不在每次按键时复制完整页面；`fullText` 只在搜索/复制/保存/退出虚拟模式等显式操作时惰性合并，块数超阈值时压缩合并控制开销。
- 行/列指标由 `EditorPageMetrics` 增量维护：加载时扫描一次，之后只扫描受影响行并支持 `applyEditWithSegments` 从分段存储提供前后缀；折行行数/行高由 `EditorWrapMetrics` 按行缓存并用 Fenwick 树维护，编辑只重测受影响行（含行数增删），仅宽度/字号变更或换页整页重算；长行/宽字符/Tab 才调用 `TextPainter`，普通 ASCII 行用保守列宽估算。
- 页面同步防抖合并为批量 UTF-16 编辑发送 Rust；保存/翻页/搜索/重载前按顺序 flush 待处理增量；页面同步失败保留队列并阻止保存旧内容。搜索/高亮请求有取消序号与防抖合并，语法高亮按可见范围查询并在编辑后先局部调整缓存。
- 顶部标签/搜索侧栏/滚动条/行号栏由 Flutter 绘制；跨页全局行号使用 Rust `filesTextLayout` 返回的每页换行计数换算，非末页尾部空行不重复编号。

## 4. 独立编辑器与 IPC

- 桌面独立编辑器进程与 Web `/editor` 通过 JSON Lines IPC 或 Web RPC 使用同一 Engine。
- 主进程 `EditorIpcServer` 与客户端 `RemoteEditorClient` 共享协议 codec；Linux/macOS 通过仅回环 TCP + 权限 600 endpoint 文件连接，Windows 使用继承的 stdin/stdout 管道；服务端拒绝非回环来源并常量时间校验 token。
- 关闭文档握手有界等待并记录超时/断连原因；关闭窗口/退出对编辑器 IPC 停止有上限保护并记录日志；`documents_changed`/focus/文本编辑事件驱动独立编辑器同步刷新，空闲仅保留低频兜底轮询。

## 5. 相关代码与测试

- Rust：`crates/rsterm-highlight/src/*`、`crates/rsterm-session-core/src/file_manager.rs`、`crates/rsterm-engine/src/text.rs`、`flutter/rust/src/api/engine/{file_text.rs,file_text_editor.rs,open_files.rs,file_editor.rs}`。
- Flutter：`flutter/lib/src/features/files/{text_editor_*.dart,editor_page_metrics.dart,editor_wrap_metrics.dart,editor_virtual_text.dart}`、`flutter/lib/src/app/{editor_*.dart}`。
- 测试：`engine::integration_tests::files`、`engine::tests::text_*`、`flutter/test/editor_page_metrics_test.dart`、`editor_virtual_text_test.dart`、`text_editor_virtual_test.dart`；矩阵见 [../testing.md](../testing.md)。
