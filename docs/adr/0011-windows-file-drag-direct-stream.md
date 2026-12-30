# ADR-0011: Windows 文件拖出直写（虚拟文件流）

- 状态：Accepted
- 日期：2026-12-30
- 相关代码：`flutter/lib/src/features/files/file_drag.dart`、`flutter/rust/src/api/engine/drag_stream.rs`、`flutter/rust/src/api/engine/file_operations.rs`、`flutter/rust/src/api/engine/sidebar_files.rs`、`crates/rsterm-connection/src/{sftp_endpoint.rs,sftp_mux.rs}`、`crates/rsterm-fs/src/sftp.rs`

## 背景

当前远端 SSH 文件拖出时，先把文件完整下载到应用私有临时目录，再把临时路径交给系统拖拽源。Windows 目标程序（如 Explorer）在拖放后可能异步复制文件，若此时关闭来源会话或立即清理拖拽临时目录，复制会因源文件消失而失败；同时完整下载一份临时副本也会占用额外磁盘和等待时间。

双栏文件管理器内部复制/移动已经是直接写目标路径，不依赖拖拽临时文件；问题集中在**跨应用拖出**。

## 用户要求

1. **Windows 优先实现拖拽直写**：远端普通文件通过 Windows OLE 虚拟文件（`CFSTR_FILEDESCRIPTOR` + `CFSTR_FILECONTENTS`，`IStream`）按需流式提供给目标程序，由目标程序直接写入它选择的落点，应用侧不先完整落一份临时副本。
2. **双栏文件管理器保持直接写**：内部复制/移动继续由应用直接写入目标目录；外部拖出在 Windows 走同一直写链路。
3. **不支持直写的场景保留临时目录回退**：Linux 等未实现虚拟文件流的平台、远端目录/混合条目、准备失败或不满足直写条件时，继续把远端文件物化到临时目录并交给系统拖拽源。
4. **临时目录生命周期绑定来源会话**：拖拽会话结束时不立即删除临时目录；回退场景的临时目录仅在所属来源会话关闭（手动关闭/自动关闭）时清理，切换页面或销毁文件页面都不删除，去掉定时延迟清理与页面销毁清理。
5. 保留拖拽期间的取消、错误反馈和资源上限：目标取消读取时停止拉流；SFTP 读取失败时让目标复制失败并返回明确错误；会话关闭时释放登记流/临时目录。

## 决策

### 1. Windows 远端普通文件使用虚拟文件流

- `files_prepare_drag` / `terminal_files_prepare_drag` 在 Windows 上检查选中远端条目的元数据：
  - 全部为普通文件（非目录）且元数据可用时，不下载到临时目录；为每个文件在 Engine 登记一个拖拽流句柄（随机 `stream_id`、来源会话、`Arc<SftpClient>`、远端路径、大小、偏移），返回 `FileDragData.virtual_files`。
  - 否则回退当前临时目录物化路径。
- Dart `configureFileDrag` 在 `virtual_files` 非空时使用 `DragItem.addVirtualFile` + 通用二进制 `SimpleFileFormat`：
  - `provider` 先以文件大小调用 `sinkProvider(fileSize: size)`，循环调用 Engine `files_drag_stream_read` 拉取有界块（默认 1 MiB）并写入 sink；
  - 收到 `progress.onCancel` 时停止拉取并调用 `files_drag_stream_close`；
  - 读取/流错误通过 `sink.addError` 交给系统，正常读完调用 `sink.close`；
  - 每次拖拽流在结束时释放。
- Engine 新增按块读取 API：`files_drag_stream_read(stream_id, max_bytes)` 返回 `FileDragChunkData { data, done, error }`，`files_drag_stream_close(stream_id)` 释放句柄；流句柄按来源会话登记并在会话关闭时统一移除。
- 底层 SFTP 按拖拽流维护持久顺序读句柄（`SftpRequest::OpenReadStream` / `ReadStream` / `CloseReadStream`）：每个流打开文件一次，后续 1 MiB 分块直接顺序读取并复用 `russh-sftp` 内部预读流水线；取消、错误结束或会话关闭时释放句柄。
  - 早期 `ReadRange` 每 256 KiB 重新 open/seek/close 并丢弃 `russh-sftp` 的预读请求，导致大量 RTT 与已传输预读数据浪费；1 MiB 分块 + 持久流避免每块重新探测和重复预取，同时不在 Dart 内存中加载整个远端文件。
- 不改变拖拽视觉效果和本地文件拖出路径；本地文件仍直接提供文件路径与 Windows `Shell IDList Array`/`Preferred DropEffect`。

### 2. 失败/非 Windows 回退临时目录

- Linux/macOS（本阶段未接入虚拟文件流的平台）、远端目录、混合条目、元数据探测失败、SFTP 会话不具备直写能力时，保留现有 `download_with_progress` 到私有 `rsterm-drag-*` 临时目录的逻辑。
- Engine 按来源会话登记这些临时目录，生命周期完全绑定来源会话；删除时机仅为：
  - 手动关闭会话 / SSH 自动关闭会话。
  - 拖拽会话结束、切换当前会话、销毁或重建文件页面都不删除临时目录；Flutter 页面不再持有或主动清理临时目录。
  - 不再使用定时延迟清理，也不提供页面级清理入口。
- 直写与回退都由同一份 `FileDragData` DTO 表达：`paths/temp_dir/shell_id_list` 用于物化路径回退，`virtual_files` 用于 Windows 直写。

### 3. 平台矩阵

| 平台 | 远端文件拖出策略 | 说明 |
|------|------------------|------|
| Windows | 虚拟文件流直写（普通文件优先） | `addVirtualFile` 走 `CFSTR_FILEDESCRIPTOR`/`CFSTR_FILECONTENTS`；目录/异常回退临时目录 |
| Linux | 临时目录物化 | XDND/`text/uri-list` 通常要求本地真实路径；随会话关闭清理 |
| macOS | 暂保留临时目录 | 已有虚拟文件能力但本轮优先 Windows，后续可复用同一流式 API |
| Web | 不支持系统文件拖出 | 沿用现有能力边界 |

## 后果

### 正面

- Windows 拖出远端文件不再等待完整下载，不占用整份临时磁盘空间。
- 目标程序自己决定最终落点并直接接收字节流。
- 回退路径临时文件不会在拖拽会话结束瞬间被删掉，降低 Explorer 异步复制失败概率。
- 来源会话关闭时回收该会话登记的回退临时目录和直写流句柄；其他会话的临时目录不受影响。
- 页面切换/销毁不清理临时目录，也不关闭直写流：回退路径的临时文件继续可供目标程序复制，直写流继续由来源会话提供，直到读完、取消或来源会话关闭。

### 代价与风险

- Windows 虚拟文件依赖目标程序对 `CFSTR_FILEDESCRIPTOR`/`CFSTR_FILECONTENTS` 的支持；少数第三方程序兼容性较差，失败时不会自动重试临时目录（后续可评估回退提示）。
- 持久 SFTP 文件句柄每个流占用一个远端句柄；SFTP 内部预读会提前拉取数 MiB 数据，取消时已发出的预读字节可能无法回收。块大小仍按 1 MiB 上限平衡吞吐与 FRB 内存占用。
- 远端目录暂不支持虚拟文件树，仍走临时目录。
- **复制进行中关闭来源会话会中断复制**：回退路径把文件物化到 `rsterm-drag-*` 临时目录后，目标程序（如 Explorer）会从该临时目录异步复制；此时手动关闭/自动关闭来源会话会删除该会话的临时目录，尚未完成的目标复制会失败。切换当前会话或销毁文件页面不再删除临时目录，因此不会因页面切换中断复制。直写路径不依赖临时目录，但读取仍通过来源会话的 SFTP 连接；关闭来源会话会终止连接并清理登记流，正在读取的目标复制同样会失败。本轮不延迟关闭会话，用户应在目标复制完成后再关闭来源会话。

## 验收标准

- Windows 拖出远端普通文件时 `FileDragData.virtual_files` 非空、无 `temp_dir`，不产生 `rsterm-drag-*` 临时文件；目标端（Explorer 等）能完成复制且源应用不先完整下载。
- 多文件选择、空文件、大文件、取消/错误路径可结束流且不泄漏句柄。
- 非 Windows 或远端目录仍走临时目录回退，拖拽结束、切换页面或销毁文件页面都不删除，手动/自动关闭来源会话后该会话的目录被清理。
- `files_drag_stream_read` 有单次 1 MiB 块大小上限，持久 SFTP 流在关闭/取消/会话关闭时释放；Rust/Flutter 门禁与测试矩阵同步更新。
- 文档明确记录：目标程序仍在从临时目录或直写流复制时，关闭来源会话会中断复制；页面切换/销毁不会清理临时目录。

> 实现记录（1.3.7）：已接入 `FileDragStreamData`/`FileDragChunkData` DTO、Engine `files_drag_stream_read`/`files_drag_stream_close`、SFTP `FileProbe` 与 Flutter `addVirtualFile` provider；普通远端文件在 Windows 走直写，其他场景保留临时目录回退，Web 服务端显式关闭直写。回退临时目录生命周期完全绑定来源会话，页面销毁不再清理；复制进行中关闭来源会话的中断语义已同步记录到 [已知限制](../user-guide/zh-CN/known-limitations.md)。

> 传输优化（1.3.8）：Dart 默认分块提升到 1 MiB；SFTP 改为每流持久文件句柄（`OpenReadStream` / `ReadStream` / `CloseReadStream`），连续复用 `russh-sftp` 内部预读流水线，避免每 256 KiB 重新 open/seek/探测并丢弃预取的网络浪费。
