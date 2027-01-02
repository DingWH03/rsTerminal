# 运行时与工程架构

本文描述 Engine 分层/锁域、Flutter 应用结构、持久化与日志、构建测试发布及演进约束。模块细节见 [terminal.md](terminal.md)、[connection.md](connection.md)、[editor.md](editor.md)、[web.md](web.md)、[memory.md](memory.md)。

## 1. Engine 分层与边界

- `flutter/rust/src/api/engine/` 是 FRB 薄适配器：按职责拆分 `sessions`（生命周期/连接/tick 合并）、`terminal`（输入/帧/搜索）、`open_files`/`open_jobs`（异步打开）、`file_editor`/`file_text_editor`/`file_text`、`file_operations`/`file_panes`、`drag_stream`、`sidebar_files`、`monitor`、`memory`、`dto` 等子模块；只负责 DTO 映射、FRB 导出与会话工作流编排。
- `rsterm-engine` 无头 crate 承载可复用状态与纯逻辑：`state`（写时复制 `Catalog`、`SessionRegistry`/`SessionSlot`/`TerminalEntry`/`SessionEntry`、泛型 `RuntimeState`、`JobStore`、`PendingPrompt`）、`file_panes`/`text`/`session_helpers`/`file_jobs`/`file_errors`/`edit_monitor`/`input_route`/`tick_pool`/`runtime_wake` 等；不得依赖 Flutter/FRB（`scripts/check-engine-boundary.sh` 守卫）。
- 领域 crates：`rsterm-terminal`（VT/屏幕/帧）、`rsterm-session-core`（会话/文件/传输/页式编辑）、`rsterm-highlight`、`rsterm-connection`、`rsterm-fs`、`rsterm-remote`、`rsterm-data`、`rsterm-config`、`rsterm-platform`、`rsterm-logging`、`rsterm-server`。

## 2. 锁域与调度

- **Catalog 域**（`Arc<Mutex<Arc<Catalog>>>`，写时复制）：偏好、Profile、连接、命令、用户、SSH 密钥与 `persist`/`persistence_gate`。热点只取 `Arc<Catalog>` 快照，配置写入通过写时复制替换快照；持久化写盘不持 catalog 锁等待 tick/frame。
- **Session 域**：`SessionRegistry` 仅在查找/快照/增删时短锁；每个 `SessionSlot` 独立 `Mutex<SessionEntry>`；终端 `TerminalEntry` 持有 `ActiveSession`、`frame_cache` 与 `row_cache`，文件会话为 `FileManagerSession`。
- **Runtime 元数据域**：`RuntimeState` 保存 `focused`、`sessions_dirty`、`command_finish_seen`、`session_info_cache` 与 `runtime_wake`；文件打开任务（`JobStore`）、编辑监视（`MonitorStore`）与主机密钥提示（`PromptStore`）各自独立锁。普通输出 tick 只在 `SessionInfo` 实际变化时置 `sessions_dirty`；前台命令探测缓存短周期刷新，避免每 tick 读取 `/proc`。
- **Input 路由域**：`InputRoute` 独立表保存连接发送者与活动端口；`send_bytes`/`send_text`/鼠标/滚轮快路径不等待会话锁；`scroll` 使用 `try_lock`，忙时写原子最新偏移槽由下次 tick/取帧应用；`paste`/`resize`/`switchPort` 等修改状态操作走异步绑定。
- **Tick 门与 worker**：`tick_gate` 串行化完整 tick；`TickPool` 使用 2–4 个持久 worker 并行推进多个脏终端，结果按原会话顺序合并；每会话每次 tick 排空输出有预算，超时/阻塞不拖累其他会话。
- **锁中毒恢复**：锁统一 `lock_recover`；SQLite、SFTP、临时目录清理、本地指标采样、目录枚举/容量查询等重 I/O 在状态锁外执行；多锁顺序固定为 Catalog 快照 → Runtime 元数据 → Registry 查找 → 会话锁。
- **热路径快照**：终端帧在会话 worker 中按 revision 发布不可变 `Arc`，同 revision 取帧免会话锁；`RuntimeWake` 合并事件唤醒 Flutter/Web/headless 消费方；Web 服务端订阅同一事件源。

## 3. Flutter 应用结构

- 入口：`flutter/lib/main.dart`（桌面/移动；`--editor` 进入独立编辑器，主窗口启动先获取配置目录 `app.instance.lock` 单实例锁，失败显示紧凑的已在运行提示窗口）与 `flutter/lib/main_web.dart`（加载内置 CJK 字体回退后启动共享应用）。 Linux runner 也会按 `--editor`/编辑器入口为独立编辑器选择 `com.dingvero.rsterminal.editor` 应用 ID 与 `StartupWMClass`，与主窗口的 `com.dingvero.rsterminal` 区分，保证 COSMIC 等 Dock 正确关联窗口与桌面条目。
- `lib/src/app/`：`app_controller*.dart` 按偏好/会话/编辑器/文件拆分 UI 派生状态与操作，不复制 Rust 业务逻辑；`bridge_io.dart`（FRB/编辑器 IPC）与 `bridge_web.dart`（HTTP JSON-RPC）实现共享 `BridgeContract`，analyzer/契约测试保证两端一致；`web_json_codec.dart` 由 `scripts/generate_web_codec.py` 从 Rust DTO 生成。
- `shell*.dart`/`shell/`：主壳、侧边栏、任务切换器、标题栏与菜单；`SessionInfo` 提供稳定身份字段（`name`/`host`/`activity`/`label`），侧栏、任务切换器与标题栏共享同一身份/状态层级；侧栏支持活动会话排序并与任务切换器共享顺序。
- `lib/src/features/`：`terminal/`、`files/`、`connections/`、`commands/`、`home/`、`monitor/`、`settings/`；`lib/src/rust/` 为 FRB 生成绑定（不手改）；`lib/src/app/editor_*` 为独立编辑器与 Web `/editor` 页面。

## 4. 持久化、日志与安全边界

- `rsterm-data` 使用 SQLite 持久化连接、用户、SSH 密钥、终端 Profile、偏好与命令；可选数据库加密：随机数据密钥由用户口令经 Argon2id 派生 KEK 包装，数据库 AES-256-GCM 加密，自动解锁密钥 `db.key` 与库同目录、权限受限；启用/关闭加密采用原子落盘与失败清理，目录/库异常 fail-closed 阻止写入。
- 主应用单实例锁 `app.instance.lock` 使用跨进程独占文件锁；独立编辑器与 `rsterm-server` 不获取该主窗口锁。`rsterm-server` 的配置目录使用 `rsterminal-server` 后缀（`rsterm-data::set_config_dir_suffix`），与桌面版 `rsterminal` 目录分离，可同时运行。
- 凭据明文只作为输入；UI DTO 只返回 `has_*` 标记，敏感类型 `Debug` 脱敏，内存凭据/密钥材料使用 `zeroize`；临时文件/目录使用 0700/0600 权限并避免可预测路径/竞争。
- `rsterm-config` 定义默认偏好、主题与 Profile；主题导入支持 iTerm2 `.itermcolors` 与 Windows Terminal JSON；字体导入校验 `.ttf/.otf/.ttc` 并复制到配置目录 `fonts/`。
- `rsterm-logging` 统一 Rust/Flutter 日志转发、轮转与保留，提供日志路径、尾部截断与脱敏的单一事实源；诊断/关于页通过认证 RPC 获取已脱敏日志摘录。
- `VERSION` 为唯一版本源；版本/文档/生成物校验脚本见 [../development.md](../development.md) 与 [../release-process.md](../release-process.md)。

## 5. 构建、测试与发布

- Rust 门禁：`cargo fmt --all -- --check`、`cargo check --workspace --all-targets`、`cargo clippy --workspace --all-targets --all-features -- -D warnings`、`cargo test --workspace`、`RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps`。
- Flutter 门禁：`flutter analyze`、`flutter test`、`scripts/generate_web_codec.py --check`；共享 API/DTO 改动后重新生成 FRB 并运行 `check-frb-generated.sh`、契约测试与 Web codec 检查。
- 文档门禁：`python3 scripts/check-docs.py` 检查当前 `VERSION` 与 `features.md`/`roadmap.md` 的版本元数据、全仓 Markdown 相对链接以及 `en.yml`/`zh-CN.yml` key/占位符一致性；`scripts/check-version.sh`、`check-third-party-notices.sh`、`check-engine-boundary.sh` 同属门禁。
- 集成测试：Web 黑盒用例在 `crates/rsterm-server/tests/web_server/`（真实子进程 + 回环临时端口）；Engine 组件用例在 `flutter/rust/src/api/engine/integration_tests/`（独立临时 SQLite）。矩阵与夹具见 [../testing.md](../testing.md)；UI 规范见 [../ui-guidelines.md](../ui-guidelines.md)。
- 打包：`packaging/` 包含桌面/移动 Flutter 构建、Linux tarball/AppImage/Arch/deb、Windows 安装包/便携包、Web 服务端 tar/AppImage；分支模型 Develop → RC → Master → Release 与资产/签名规则见 [../release-process.md](../release-process.md) 与 [../development.md](../development.md)。

## 6. 演进约束

- 新功能优先落在 Rust 业务层与 Engine，Flutter 仅做投影/交互；不得把已抽离逻辑写回桥接层。
- 修改 `flutter/rust/src/api/**` 必须同步 FRB 绑定、Web JSON codec/契约测试与编辑器 IPC；API/DTO 变更需重新生成，不手改生成文件。
- 认证/凭据/路径/主机校验/安全默认值改动必须补测试与安全/协议文档；不可用文档承诺替代实际验证。
- 大型 UI/性能改动优先做边界隔离（页式缓冲、视口绘制、按需缓存、缓存失效），避免在单一全局锁或整页渲染路径上线性放大；新增热点需补可复现基准/回归测试并记录于 [../performance.md](../performance.md)。
- 文档随实现同步：已实现能力归 `docs/features.md`，未完成计划归 `docs/roadmap.md`，当前架构事实归 `docs/architecture/*.md`，历史过程归档到 `docs/archive/`。
