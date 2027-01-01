# ADR-0004: 大文件分页虚拟编辑器与 Rust 高亮引擎

- 状态：Accepted
- 日期：2026-12-27
- 相关代码：`crates/rsterm-highlight/`、`crates/rsterm-session-core/src/file_manager.rs`、`flutter/rust/src/api/engine/file_text*.rs`、`flutter/lib/src/features/files/text_editor*.dart`、`flutter/lib/src/features/files/syntax/highlighting_text_controller.dart`

## 背景

200 MiB 日志若一次性放进 Flutter `TextField` 或让前端分词/测量全部行，会导致首帧卡顿、内存暴涨、颜色截断与滚动条滑块跳变。目标是在普通内存预算内（允许高配机器单文件约 1 GiB 上限）保持滚动流畅、颜色渐进出现且不阻塞 UI，并支持超过 8000 个 token 的长日志完整着色。

## 决策

1. **Rust 页式工作副本**：
   - 文本文件上限 200 MiB；Rust 按 2 MiB 分页（超长行 >256 KiB 在安全边界切开），保存时由 Rust 拼接全部页并做冲突检测。
   - 每页缓存修订号、换行计数与高亮句柄；Flutter 只拉取当前页。
2. **虚拟化视图与换行支持**：
   - 页面 >64 KiB 时无论 `editorWordWrap` 是否开启都只挂载滚动位置附近约 240 行（前后缓冲）到 `TextField` 外层 `SingleChildScrollView` 中；外层是唯一交互滚动容器。
   - 换行模式按行折行高度建立 `lineTops` 并按宽度/字号/文本缓存，窗口顶部/高度、行号、滚动内容高度统一使用该映射；普通 ASCII 行保守估算，长行/宽字符/Tab 用 `TextPainter` 精确测量。
   - 行号栏和状态栏使用全局行号：Rust 提供每页换行计数，前端跳过非末页末尾换行产生的空行编号，避免第一页末尾与第二页首行重复（6740/6741）。
   - 滚动条只接受外层垂直视口（`depth == 1`）通知，忽略虚拟 `TextField` 内部嵌套滚动通知，避免滑块长度跳变。
3. **Rust 后台高亮**：
   - 新增独立可扩展 crate `rsterm-highlight`：`SyntaxProvider`/`SyntaxRegistry`，内置语言 provider 与 fallback log provider；共享线程池按可用 CPU 线程并发；任务支持取消。
   - `HighlightHandle` 增量发布 UTF-16 span 到只增缓存，达到 250000 span 上限返回 `truncated` 而不是静默截断；每页只保留一个最新任务槽位，快速编辑/翻页直接替换旧任务文本，避免队列堆积。
   - Flutter 按当前窗口字符范围通过 `filesTextHighlight` 请求 span，累计缓存并二分定位；局部编辑只平移/删除受影响 span，滚动不清空已有高亮；状态栏显示截断提示。
4. **只保留当前页高亮缓存**：翻页时 `release_other_highlights` 清理其他页缓存，控制 200 MiB 文件遍历多页后的内存占用。

## 后果

### 正面

- 渲染工作量和文件总大小解耦；200 MiB 日志滚动仅布局几十 KiB 窗口。
- 自动换行、全局行号、渐进着色、慢速拖动滚动条在大文件下保持一致。
- 分词/UTF-16 偏移换算/缓存都在 Rust，Flutter 主线程不阻塞。

### 代价/风险

- 页面按 2 MiB 分页，跨页按页导航；窗口切换会清理局部撤销历史。
- 虚拟 `TextField` 与 `lineTops` 逻辑复杂，需要回归测试保护换行/行号/滚动条/编辑同步。
- 高亮只保留当前页，翻页回来会重新分词（受后台渐进显示保护）。

### 缓解

- Rust/Flutter 均有针对 200 MiB 场景的单元/widget 测试（>8000 token、换行虚拟化、跨页行号、滚动条通知）。
- 把架构与流畅性设计单独记录在 `architecture/editor.md`。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 整页 `TextField` + 全量高亮 | 布局/内存/span 上限问题，已实测 200 MiB 卡顿与截断 |
| Flutter 端正则分词 | 主线程阻塞、性能不可控，无法利用多线程缓存 |
| 一次性返回全页所有 token | 网络/DTO 体积与前端解析阻塞，浪费可视范围外工作 |

## 验证

- `rsterm-highlight` 测试：UTF-16 offset、增量缓存、取消/revision、截断上报、快速 revision 合并。
- `HighlightingTextEditingController` 测试：超过 8000 tokens 完整渲染。
- 编辑器 widget 测试：虚拟窗口编辑/滚动/保存、自动换行大页面、跨页全局行号、滚动条通知过滤。
- Flutter 完整测试 69 项（当时基线）与 Rust workspace 测试。

> 实现更新（1.3.3，`ISSUE-002`）：分页/虚拟窗口之外，页面编辑改为增量 UTF-16 操作（`filesTextApplyEdit`）并在 Rust 应用/返回紧凑指标，Flutter 用 `EditorPageMetrics`/`EditorWrapMetrics` 局部更新受影响行与 Fenwick 折行前缀；搜索高亮由 Rust `filesTextSearchHighlights` 返回（与搜索同一 `regex` 语义）；保存/冲突/最终拼接仍在 Rust。折行行数的 `TextPainter` 测量仍由 Flutter 仅对受影响长行执行并按行缓存（宽度/字号变更时整页重算），当前页文本工作副本仍在 Flutter 状态中；结构说明见 [architecture/editor.md](../architecture/editor.md)。

> 页面尺寸更新（1.3.7）：恢复为 2 MiB 分页并将超长行切分阈值提高到 256 KiB，修复长行文件页面过小的问题。
