# 连接、文件与传输架构

本文描述连接层（本地 PTY、SSH/SFTP、串口、BLE）、Shell 集成、远端监视，以及文件管理器/传输路径。终端屏幕与帧细节见 [terminal.md](terminal.md)，持久化/锁与调度见 [runtime.md](runtime.md)。

## 1. 统一连接接口

`rsterm-connection` 向 Engine 暴露统一 `ConnectionHandle`：

- 输出 `ConnOut`（数据、端口数据、resize/winch、关闭）与输入 `ConnIn`（数据、状态、端口事件）。
- 所有连接线程到 Engine 的输出事件经有界 `sync_channel`（32 事件）发送；读取线程在队列满时阻塞形成背压，不静默丢弃终端字节。队列容量/当前事件与字节/峰值计数供内存诊断使用。
- 本地 PTY 与 SSH 输出收集支持字节预算 drain；PTY 单次 burst 上限 64 KiB，SSH 内部桥接使用有界 Tokio channel；`ConnIn` 状态/端口与数据共享同一有序队列。
- 连接状态变化（含 SSH 认证失败）写入连接状态并触发 `RepaintNotifier`/`RuntimeWake`，Engine 随后 tick 将 connecting 更新为 error/closed；关闭清理在状态发布后执行，避免等待网络退出导致会话不结束。

## 2. 各传输实现

### 2.1 本地 PTY（`local.rs`）
- Unix PTY master 子进程退出返回 `EIO` 按正常 `Closed` 处理；读取线程结束清理会话级临时脚本/目录。
- 支持本地 Shell 集成脚本启动、工作目录与终端尺寸/resize。

### 2.2 SSH（`ssh.rs`、`ssh_auth.rs`、`host_keys.rs`、`ssh_config.rs`、`ssh_keys.rs`）
- `russh` PTY + 单连接复用 SFTP + 状态 agent；每个 SSH 连接使用独立 2-worker Tokio runtime，将连接读循环与 SFTP/端口转发任务隔离。
- 认证按配置私钥 → SSH agent（`SSH_AUTH_SOCK`/Windows OpenSSH 管道）→ 环境密码（legacy）→ 密码 → keyboard-interactive → none；`ssh_auth.rs` 处理强制/回退顺序。
- 主机密钥通过 `~/.ssh/known_hosts` 校验（`RSTERM_KNOWN_HOSTS` 可覆盖，Android 用应用数据目录）：未知主机需用户确认 SHA256 指纹后才持久化，已知主机变更拒绝；写入使用私有目录/文件和文件锁。
- `~/.ssh/config` 解析具体 Host 条目（HostName/User/Port/IdentityFile/ProxyJump）；ProxyJump 支持多级跳板/已保存连接引用；端口转发支持本地 `-L`、远程 `-R` 与 SOCKS5 动态 `-D`。
- 认证失败/连接失败/通道关闭带超时；SFTP Shutdown 与关闭会话对后台任务执行中止与有界回收。

### 2.3 SFTP（`sftp_mux.rs`、`sftp.rs`）
- SSH 连接上复用 SFTP subsystem，供文件管理器、传输、外部编辑器与状态脚本上传使用；拖出直写可保存持久顺序读文件句柄。
- 目录列目录/stat/权限修改需要的远端 uid/gid 名称表按会话缓存（首次读取 `/etc/passwd`/`/etc/group`，后续复用），避免每次目录操作重复打开/读取。
- 目录列表在调用线程把连接层条目映射为 `rsterm-fs::FileEntry`（`ListDirReceiver`），不再每个目录请求创建 OS 线程；后台 SFTP 请求任务使用有界 `JoinSet` 并回收完成任务。
- `rsterm-fs` 提供本地/SFTP 客户端与断点续传传输；本地 `list_dir` 与 SFTP 列表排序使用预计算排序键。

### 2.4 串口与 BLE（`serial`、`ble.rs`）
- 统一映射到端口/数据事件与状态唤醒；BLE mux 解码使用读偏移游标，一次压缩已消费字节，批量小帧不重复 `Vec::drain` 搬移。

## 3. Shell 集成与远端监视

- `shell_integration/` 按 shell 分模块生成启动计划：bash/zsh/fish/POSIX sh-dash-ksh/tcsh/xonsh/nu/PowerShell/cmd；仅注入临时脚本/参数，不修改用户持久配置。
- zsh 使用临时 `.zshenv`/`.zprofile`/`.zshrc` shim，并在用户配置加载前后恢复/取消导出 `ZDOTDIR`；fish/POSIX/xonsh/nushell 分别通过启动命令/`ENV`/`--rc`/`--config` 注入；旧版 fish 不支持时回退普通登录 shell。
- Windows 本地与 OpenSSH 检测 PowerShell/cmd 并注入 OSC 7/133 提示符标记；PowerShell 在 PSReadLine 可用时注册命令开始钩子。
- tmux 新窗格使用版本化私有运行时 helper（`$XDG_RUNTIME_DIR/rsterm/shell-integration/v1/tmux/...`，0700/0600、内容寻址、`manifest.json` + `cksum` 完整性校验）；wrapper 在文件缺失/损坏时回退普通登录 shell。关闭会话不删除运行时 helper，detached tmux server 后续新窗格仍可用；远端 SSH 在 SFTP 可用时上传同一稳定 helper，失败回退会话级方案。
- 远端状态由 `rsterm-remote` POSIX agent 采样；本地/远端统一收集 CPU/内存/网络与磁盘（真实块设备/常见伪文件系统排除/最多 64 挂载点）；磁盘每 60s 采样，CPU/内存/网络约每秒，历史曲线保留最近 60s。

## 4. 文件管理器与传输

- `rsterm-session-core` 的 `FileManagerSession`/`FilePaneState`/`FileTransferState` 管理本地双栏与 SSH SFTP+本地双栏。
- 目录列表只保存规范 `all_entries` 与 `visible_indices`，不复制条目字符串；筛选使用预编译 `NameMatcher`（一次编译正则、缓存小写 query；ASCII 路径大小写不敏感匹配不分配），排序预计算键（`sort_by_cached_key`）；递归搜索复用同一 matcher。
- 本地目录枚举/磁盘容量与本地面板 mtime 探测在后台线程完成，结果由后续 tick 提交；文件导航的本地枚举在会话锁外执行；文件网格预览单批最多 12 路径、每目录最多 8 项、远端并发最多 2。
- 传输队列后台执行本地复制/移动、SFTP 上传/下载与远端重命名；冲突策略 `skip`/`rename`/`overwrite`；上传/下载使用 `.rsterm-part` 续传与原子替换；单任务文件/目录并发最多 4 路，失败/取消清理临时目录；SFTP/读写只约束单请求超时，不截断持续推进的大文件传输。
- 文件帧按目录/面板状态 revision 更新，传输进度走独立的轻量 `filesTransfer` 投影；传输 tick 不递增目录帧 revision，Flutter 仅在传输活跃时轮询轻量进度，避免大目录 DTO 反复重建/回传。
- 文件操作路径统一经过 `validate_relative_path`/`validate_entry_name`，拒绝空路径、NUL、绝对路径、`.`/`..` 与非法单段名；符号链接打开按解析目标处理；本地目录复制拒绝符号链接目录环路，失败清理暂存目录。
- Windows 拖出远端普通文件优先使用 OLE 虚拟文件流（`CFSTR_FILEDESCRIPTOR`/`CFSTR_FILECONTENTS`）按需读取，单块 1 MiB 并持久复用 SFTP 顺序读文件句柄；Dart 将块切成 16 KiB 小片写入并让出事件循环。临时目录回退绑定源会话生命周期，仅关闭来源会话时清理；页面切换不清理；目标复制未完成时关闭来源会话会中断复制（见 [ADR-0011](../adr/0011-windows-file-drag-direct-stream.md)）。
- 文件打开任务全局并发上限 8，连续 3 分钟无进展超时回收，完成结果按完成时间保留 5 分钟供 UI 取用；外部修改监视本地/远端探测在后台线程、并发最多 8；外部打开文件探测不在会话锁内。

## 5. 相关代码与测试

- Rust：`crates/rsterm-connection/src/*`、`crates/rsterm-fs/src/*`、`crates/rsterm-remote/src/*`、`crates/rsterm-session-core/src/{file_manager.rs,files_cache.rs,transfer/*,listing.rs}`、`crates/rsterm-engine/src/{file_panes.rs,file_jobs.rs,edit_monitor.rs}`。
- 测试：`engine::integration_tests::files`、`crates/rsterm-connection`/`rsterm-fs`/`rsterm-session-core` 单元测试、真实临时目录/SFTP 隔离用例；矩阵见 [../testing.md](../testing.md)。
