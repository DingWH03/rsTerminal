# ADR-0005: SFTP 断点续传与并行传输队列

- 状态：Accepted
- 日期：2026-12-27
- 相关代码：`crates/rsterm-connection/src/{sftp_mux.rs,sftp_endpoint.rs}`、`crates/rsterm-fs/src/{sftp.rs,transfer_progress.rs}`、`crates/rsterm-session-core/src/{transfer.rs,transfer/execution.rs}`

## 背景

传输中断/失败后重试会从头开始，大文件重复传输耗时且浪费带宽；单线程逐文件处理在上传/下载大量小文件或目录时速度受限；并发下载/上传时进度快照需要区分每个文件。

## 决策

1. **基于 `.rsterm-part` 的偏移续传**：
   - 上传/下载先写同目录临时文件 `.<name>.rsterm-part`，记录已完成字节数；重试时读取临时文件大小（不超过目标总大小，超出则归零）并从对应偏移继续。
   - 下载完成后本地重命名为目标文件；上传完成后远端移除同名旧目标（若存在）并将临时文件重命名为目标。
   - 失败/取消保留 `.rsterm-part`，支持后续重试续传。
2. **重试复用目标映射**：
   - `TransferJob` 持有 `resume_targets`（源路径→已解析目标路径）的共享映射；重试沿用首轮冲突策略解析结果，避免已完成/部分文件在重试时被改名为 `(1)`。
   - 远端到远端复制使用按 job/index 固定的临时目录，确保重试可复用部分文件。
3. **并行队列与进度**：
   - 任务内多文件/目录子项最多 4 路并发（`for_each_parallel` 与 SFTP `FuturesUnordered` 限流）。
   - SFTP 工作线程改为多线程运行时并发调度请求；共享会话的 `sftp_mux` 通道也通过 `JoinSet` 并发处理。
   - `ByteProgress` 增加基于 token 的并发文件进度 API，`SftpProgress` 提供默认兼容方法；UI 仍只读取 `TransferSnapshot`。
4. **目录传输统一由 SFTP 层递归**：`upload_local_path` 委托 sftp_mux 递归处理目录，从而目录子文件也享受并发与续传。

## 后果

### 正面

- 中断重试可从中断处继续，节省带宽/时间；已完成文件保留在原目标。
- 多文件/目录传输并行度提升；进度按文件独立可靠。
- 保留冲突策略（skip/rename/overwrite）语义与 UI 现有传输面板。

### 代价/风险

- 传输目录中会短暂出现隐藏的 `.rsterm-part` 文件；异常终止后需后续重试清理或人工处理。
- SFTP 并发依赖服务端并发通道/响应支持；多线程运行时增加少量线程。
- 目标已存在时上传完成前的替换存在短暂时序窗口。

### 缓解

- 临时文件名固定可预测，目标完成采用重命名；仅对已解析的目标执行替换。
- `for_each_parallel` 上限 4，SFTP runtime worker 数有上限（2–4）。
- 测试覆盖偏移计算、并发 token 进度、并行遍历上限与重试映射。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 直接写目标文件并读取已有大小续传 | 目标可能已存在完整文件/被他人修改，难以区分 partial 与最终文件 |
| 仅在重试时重新下载整个文件 | 不满足断点续传要求，大文件代价高 |
| 无上限并行 | 易耗尽句柄/服务端连接，进度和错误难以控制 |

## 验证

- `sftp_mux::tests::partial_paths_and_resume_offsets_are_stable`
- `transfer_progress::tests::concurrent_file_tokens_track_independent_progress`
- `transfer::execution::tests::resume_map_keeps_resolved_destination_across_retries`
- `transfer::execution::tests::parallel_helper_visits_every_item_with_bounded_workers`
- 现有本地复制/剪切/取消/冲突测试。
