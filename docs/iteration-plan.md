# rsTerminal 改进与新功能迭代计划

本文档用于交给 AI 逐项迭代，内容来自对当前仓库的代码检视。每个任务都带有目标、涉及文件、验收标准与验证方式，建议按 P0 → P1 → P2 → 新功能 的顺序推进，一任务一提交，保持可回滚。

> 迭代协作、提交/打包门禁与文档维护规范见 [iteration-workflow.md](iteration-workflow.md)；文档索引见 [README.md](README.md)。

## 执行状态

- [x] P0-1 SSH 主机密钥策略（`cb69726`）：首次连接确认 SHA256 指纹后写入 `known_hosts`，未知主机默认拒绝，已知主机密钥变更直接拒绝；终端与 SFTP 统一校验
- [x] P0-2 Web 认证与请求边界（`18e403d`、`80d960b`）：非回环强制 token、Host/Origin/请求体/并发限制、Cookie 会话
- [x] P0-3 凭据存储与收敛（`9b6c56c`）：DTO 不再下发明文密码，新增 `has_password` 与独立设置接口，脱敏 Debug 与 `zeroize`；系统 keyring 与关闭自动解锁留待后续
- [x] P0-4 文件路径边界与编辑器 IPC 校验（`1e12206`）
- [x] D-1 文档一致性、架构文档与个人路径清理（`225ea11`，CHANGELOG 随本轮补充）
- [x] P1-1 panic 与静默失败收敛（`86c92a3`）：锁中毒恢复/错误传播、序列化错误处理、panic hook
- [x] P1-2 服务端空闲轮询与缓存刷新优化（`a45660f`）：空闲 tick 退避 120ms、会话版本按元数据变化、增量帧刷新；全局 `Mutex<State>` 拆分留待后续评估
- [x] P1-3 数据库批量持久化（`4997be6`）：`Persist::batch` savepoint 单次落盘、原子写盘 fsync
- [x] P1-4 Web codec 生成与 Bridge 契约（`a114656`）：`scripts/generate_web_codec.py`、`BridgeContract`
- [x] P1-5 超大文件拆分（`314c4f9`）：transfer 执行、文本编辑、任务切换卡片、编辑器标题栏
- [x] P1-6 关键路径测试补齐（`27beea9`）：SFTP mux/端点、传输取消/剪切、选区/粘贴、schema 迁移、终端/连接编辑 widget 测试
- [x] CI-1 CI 加固（`7329e15`）：Actions 固定 SHA、Rust 缓存、`cargo deny`、Web codec 一致性检查
- [x] F-1 已选功能：SSH agent/`~/.ssh/config` 导入（`6f5b4de`）、终端内搜索（`4351453`）、OSC 8/OSC 52/多行粘贴确认（`bcea795`）、主题/字体导入（`e4d477e`）；命令面板、分屏、更多语言等留待后续

其余条目保持为待办路线基线；已完成项以 `[x]` 标记。

### 第二轮检视（v1.2.7 现状）

第一轮计划中的 P0/P1/D/CI 项及部分 F-1 已落地（`v1.2.7`，约 200 个 Rust 测试通过，`clippy -D warnings` 通过；新增 `rsterm-highlight`、输入法候选窗优化、大文件完整虚拟化编辑、更新检查、SSH agent 与 `~/.ssh/config` 导入、终端搜索、OSC 8/52 等）。第二轮新增任务见第 6 节，当前均待处理：

- [x] R2-1 Web 轮询传输优化（HTTP/1.1 keep-alive + `webPoll` 长轮询 + generation 唤醒，空闲轮询按需返回）
- [ ] R2-2 Engine 锁治理与 panic 中毒防护
- [ ] R2-3 凭据系统收尾（known_hosts 权限/文件锁/同步已完成；系统 keyring 与关闭自动解锁待办）
- [x] R2-4 高亮工作队列合并与内存上限（每页单槽位合并最新任务；截断返回 `truncated` 并在状态栏提示）
- [ ] R2-5 主机密钥确认流程取消与超时清理
- [x] R2-6 更新检查隐私开关与离线策略（新增启动检查更新开关，关闭后不自动请求，手动检查保留）
- [x] R2-7 HTTP 响应正确性与细节（`HEAD` 保留 `Content-Length` 但不发 body，含测试）
- [ ] R2-8 数据库写入去抖评估
- [ ] R2-9 第二轮测试补齐

## 0. 执行约定（给 AI 的约束）

- 开始前阅读 `README.md`、`docs/development.md` 与相关 crate 代码，遵循仓库现有风格。
- 每次只做一个任务或一个紧密相关的任务组，不要顺手大规模重构无关代码。
- 不新增不必要的依赖；新增依赖需说明用途并更新 `Cargo.lock` / `pubspec.lock`。
- 不破坏既有公开 API、FRB 绑定或数据兼容性；若必须变更，要同步生成绑定并补充迁移。
- 提交前必须通过（与 CI 对齐）：
  ```bash
  cargo fmt --all
  cargo clippy --workspace --all-targets --all-features -- -D warnings
  cargo check --workspace --all-targets
  cargo test --workspace
  RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps
  # 涉及 Flutter 时：
  cd flutter && flutter --no-version-check analyze && flutter --no-version-check test
  ```
- 修改 `flutter/rust/src/api/**` 后需要重新生成 FRB 绑定（`flutter_rust_bridge_codegen generate`），并同步 `web_json_codec.dart`（若有新增 DTO）。
- 处理安全问题时不使用 `#[allow(...)]` 掩盖问题；测试中避免依赖真实网络与真实 `~/.ssh`。

---

## 1. P0：安全修复

### P0-1 SSH 主机密钥校验（最高优先级）

- **现状**：`crates/rsterm-connection/src/ssh.rs:46` 的 `check_server_key` 直接返回 `Ok(true)`，等价于关闭主机密钥校验，存在中间人攻击风险。
- **目标**：
  1. 校验 `~/.ssh/known_hosts`（支持默认路径，可考虑 `RSTERM_KNOWN_HOSTS` 覆盖）。
  2. 首次连接采用 TOFU（Trust On First Use）：记录未知主机指纹，并在 UI 上让用户确认指纹后持久化；或提供显式 `accept_new_host` 参数，默认拒绝未知主机。
  3. 主机密钥变更时拒绝连接并返回明确错误，UI 展示指纹与风险提示。
  4. 允许用户通过 connection/profile 设置开启“严格模式/首次信任模式”。
- **涉及文件**：`crates/rsterm-connection/src/ssh.rs`、`crates/rsterm-connection/src/params.rs`、`crates/rsterm-session-core/src/connect_params.rs`、`flutter/rust/src/api/engine/**`、`flutter/lib/src/features/connections/**`。
- **验收标准**：
  - 单元测试覆盖：已知主机校验通过、未知主机默认拒绝/确认后通过、主机密钥变更被拒绝。
  - 不依赖真实 SSH 服务端（可使用内存密钥对或 mock handler）。
  - 连接失败错误信息包含主机与指纹，不泄露私钥内容。
  - 现有 `tests/ssh_auth_fallback.rs` 仍通过。

### P0-2 收紧 Web 服务认证与请求边界

- **现状**：`crates/rsterm-server/src/main.rs`、`http.rs`、`static_files.rs`。
  - 未指定 token 时 `/api/*` 全部放行；绑定非回环地址时风险极高。
  - token 使用 `==` 比较，且允许 query string 传递。
  - 每个连接 `thread::spawn` 无并发上限，请求体允许 16MB。
- **目标**：
  1. 绑定非 loopback 地址时必须提供 token（可通过参数或环境变量），否则拒绝启动并提示。
  2. token 使用常量时间比较（如 `subtle` crate 或手写恒定时间比较）。
  3. Web 客户端优先通过 header 传递 token；支持登录后换取 `HttpOnly`/`SameSite=Strict` Cookie，或在文档中明确 query token 仅用于本地开发，避免长期停留在 URL 中。
  4. 校验 `Origin`/`Host` 防 DNS rebinding（对 `/api/*` 生效）。
  5. 增加最大并发连接数、每连接读取/写入超时与更小的请求体上限（按路由区分：RPC 与静态资源各自限制）。
  6. `static_files::resolve_static` 增加 `canonicalize` + 前缀校验，防止符号链接越界。
- **验收标准**：
  - 单元/集成测试覆盖：无 token 绑定非回环启动失败、token 错误返回 403、正确 header/query 行为、超限请求被拒绝、`../` 与符号链接逃逸被拒绝。
  - README 的 Web 服务章节同步更新启动参数与安全提示。

### P0-3 收敛敏感凭据的数据模型与存储

- **现状**：
  - `ConnectionData.ssh_password`、`UserData.password` 会随 `bootstrap` 下发到 Flutter/Web 客户端（`flutter/rust/src/api/types.rs`），且结构体 `derive(Debug)`。
  - 未开启数据库加密时密码明文存储；`secret_backend.rs` 的系统 keyring 后端仍是 stub。
  - 数据库加密开启后，自动解锁密钥文件 `db.key` 与数据库同目录，削弱静态加密效果。
- **目标**：
  1. UI 侧 DTO 不再下发明文密码：改为 `has_password: bool` / `credential_ref`，编辑时单独调用设置接口；保持旧客户端/旧数据库可读。
  2. 为包含密码/口令的类型实现脱敏 `Debug`（不输出明文），并排查日志中可能的敏感信息输出。
  3. 接入系统 keyring（Linux Secret Service / Windows Credential Manager / Android Keystore），至少让“保存口令”功能真实可用，或明确标注为仅本地数据库存储。
  4. 评估 `db.key` 与 `app.db` 同目录的威胁模型：文档化说明，并考虑将自动解锁密钥迁移到系统 keyring；提供关闭自动解锁的选项。
  5. 密钥材料使用 `zeroize` 清理（数据库数据密钥、SSH 口令缓存等）。
- **验收标准**：
  - `bootstrap` 响应中不再包含明文 SSH 密码与用户密码（测试断言）。
  - 现有连接/用户迁移后仍可正常登录 SSH。
  - 敏感 DTO 的 `Debug` 输出不包含明文。
  - 相关测试与 `cargo test --workspace` 通过。

### P0-4 文件访问与编辑器 IPC 边界检查

- **现状**：本地/远端文件操作的路径校验、IPC 服务与文件打开逻辑分散在 `rust/src/api/engine/**` 与 `rsterm-fs`。
- **目标**：审查并加固路径处理（规范化、拒绝 NUL/`..` 越界、符号链接策略一致），确认远端 SFTP 路径不会逃逸服务端约定；为文件打开 IPC 增加来源校验。
- **验收标准**：新增针对路径越界、符号链接与异常文件名的单元测试；无行为回归。

---

## 2. P1：健壮性与工程质量

### P1-1 消除生产路径中的 panic 与静默失败

- **现状**：`crates/` 中约 259 处 `unwrap()/expect()`；`serde_json::to_vec(...).unwrap_or_default()` 出错时静默返回空响应。
- **目标**：
  1. 先处理 `rsterm-server`、`rsterm-data`、`rsterm-session-core`、`rsterm-fs` 中非测试代码的 `unwrap/expect`，能返回错误的改为 `Result`，锁中毒按需处理或使用更安全的锁封装。
  2. 服务端序列化失败返回 500 并记录日志，而不是空 body。
  3. 审查 `thread::spawn` 未捕获 panic 的情况，必要时为后台线程加 panic hook/日志。
- **验收标准**：目标 crate 非测试路径 `unwrap/expect` 数量显著下降；新增或更新测试覆盖错误分支；Clippy 无警告。

### P1-2 降低全局锁竞争与轮询开销

- **现状**：`flutter/rust/src/api/engine.rs` 使用 `OnceLock<Arc<Mutex<State>>>` 单一全局锁；服务端 16ms tick 在锁内刷新缓存。
- **目标**：
  1. 评估把单一 `Mutex<State>` 拆分为按领域（会话/文件/编辑器/偏好）或使用 `RwLock`，减少轮询与 UI 请求互相阻塞。
  2. 服务端 tick 只在有变化时刷新相应缓存，降低空闲 CPU。
  3. 移动端/后台时降低轮询频率的现有逻辑保持或优化。
- **验收标准**：提供简单基准或前后对比（空闲 CPU、tick 耗时）；行为与现有测试一致。

### P1-3 数据库写入性能与可靠性

- **现状**：`crates/rsterm-data/src/persist/mod.rs` 每次变更序列化整库并原子写盘（含加密），大数据量下有写放大。
- **目标**：评估写入去抖/批处理、增量持久化或更高效的加密落盘方案；保证崩溃一致性与现有加密格式兼容（或提供迁移）。
- **验收标准**：压测/测试证明批量写入提升明显；既有加密与非加密数据库可正常打开；`db_security` 往返测试通过。

### P1-4 统一代码生成与减少重复层

- **现状**：
  - `flutter/lib/src/app/web_json_codec.dart`（约 1276 行）手写编解码与 `flutter/lib/src/rust/api/types.dart` 重复，字段变更易漂移。
  - `bridge_io.dart` 与 `bridge_web.dart` 重复实现大量 API，且 `dynamic` 类型丢失编译期检查。
- **目标**：
  1. 让 Web 编解码从类型/声明生成，或统一由 FRB/单一序列化层产出，保留现有 `web_json_codec_test.dart` 契约测试。
  2. 抽出 `Bridge` 的统一抽象/接口，IO 与 Web 各自实现，避免方法签名漂移。
- **验收标准**：两端接口一致；现有 Flutter 测试全部通过；新增生成一致性测试或 CI 校验。

### P1-5 拆分超大文件

- 候选：`crates/rsterm-session-core/src/transfer.rs`（918 行）、`flutter/rust/src/api/engine/file_editor.rs`（879 行）、`flutter/lib/src/app/shell/task_switcher.dart`（1035 行）、`flutter/lib/src/app/editor_chrome.dart`（812 行）。
- **目标**：按职责拆分模块/part 文件，不改变行为与公开路径（必要时 re-export）。
- **验收标准**：测试与静态检查全部通过，无功能变化。

### P1-6 补齐关键路径测试

- **现状**：测试集中于终端解析（约 70 个）；`rsterm-platform` 无测试，`rsterm-session-core` 仅 10 个，`rsterm-fs` 4 个；Flutter 48 个功能文件仅 15 个测试文件。
- **目标**：
  1. 为 SSH/SFTP mux、传输续传/中断、Web 认证与静态文件路径、数据库 schema 旧版本迁移补充集成测试（避免真实外网）。
  2. Flutter 增加关键 widget 测试：终端输入/选择/复制粘贴、文件操作、连接编辑、快捷键。
  3. 可引入可选覆盖率报告（仅报告，不设阻塞门槛或逐步提高）。
- **验收标准**：新增测试在 CI 稳定运行，无 flaky；不需要真实网络/设备。

---

## 3. P1/P2：文档与 CI 卫生

### D-1 文档一致性

- **现状**：
  - `README.md` 引用了不存在的 `docs/architecture-flutter-migration.md`、`docs/parity-plan.md`。
  - `README.md` 与 `packaging/dev/build-flutter.sh` 硬编码个人绝对路径。
  - `flutter/README.md` 提到不存在的 `../../locales` 与 `/work` 挂载假设。
- **目标**：
  1. 补齐缺失的架构文档（可精简），或移除失效引用。
  2. 清理个人绝对路径，统一使用环境变量与相对路径，保证其他机器可按文档构建。
  3. 更新 Web 服务安全说明、敏感配置存储说明。
  4. 增加 `CHANGELOG.md` 或发布说明约定。
- **验收标准**：文档中不存在的文件引用清零；在干净环境按 README 步骤可完成基本构建（至少命令与路径自洽）。

### CI-1 CI 加固

- **目标**：
  1. 第三方 GitHub Actions 固定到 commit SHA。
  2. 增加 Rust 缓存、`cargo deny`（许可证/依赖重复/漏洞）检查。
  3. 检查 `web_json_codec.dart` 与 DTO 的一致性（若 P1-4 完成）。
  4. 保持现有 Develop / RC / Master / Release 流程不变。
- **验收标准**：workflow 语法合法，PR 上可运行，不显著增加耗时。

---

## 4. 新功能建议

> 建议在 P0 安全项完成后再排期；以下按“投入小 → 价值高”排序，可作为独立迭代项。

### F-1 快速见效（小到中等投入）

1. **SSH agent 与 `~/.ssh/config` 导入**
   - 支持 `SSH_AUTH_SOCK` agent 认证；解析 `~/.ssh/config` 的 Host/HostName/User/Port/IdentityFile/ProxyJump 导入为连接。
   - 价值：大幅降低 SSH 使用门槛。
2. **终端内搜索**
   - 滚动缓冲区搜索（当前编辑器有搜索，但终端侧缺失）：高亮、上一个/下一个、区分大小写。
3. **命令面板**
   - `Ctrl+Shift+P` 统一入口：切换主题/配置、打开设置、连接、分屏、发送常用命令。
4. **复制粘贴与超链接增强**
   - OSC 52 写入剪贴板（带确认）、OSC 8 超链接点击打开（带安全确认）、粘贴多行确认（已支持 bracketed paste 的强化）。
5. **更多工作区布局**
   - 终端分屏（水平/垂直）、标签页拖拽排序、跨会话广播输入（需显式开关与危险提示）。
6. **配色主题与字体**
   - 导入 iTerm2 `.itermcolors` / Windows Terminal JSON 主题；支持 Nerd Font 图标字形回退；连字（ligature）可选支持。
7. **多语言与无障碍**
   - 扩充语言包（如 ja/ko/de/es），终端字体缩放与高对比度主题，键盘完整导航。

### F-2 中等到较大投入

8. **会话持久化与恢复（tmux-like）**
   - 异常退出或重启后恢复本地/SSH 会话（结合远端 shell 集成或内建守护进程）；至少支持布局、连接与工作目录恢复。
9. **SSH 端口转发与跳板机**
   - 本地/远程/动态转发（`-L/-R/-D`）UI 管理，ProxyJump 链式连接；复用现有 mux 连接。
10. **远程状态代理扩展**
    - 基于现有 `rsterm-remote` / OSC 状态协议增加进程列表、网络速率、GPU/温度、服务状态卡片，并允许自定义 agent 脚本。
11. **文件管理器增强**
    - 压缩包浏览/解压（zip/tar）、内置预览（图片/PDF/文本）、批量重命名、断点续传与传输队列优先级、拖拽到系统文件管理器。
12. **终端图像协议**
    - Sixel / Kitty graphics / iTerm2 inline images 支持，便于在终端中预览图片（与现有字形渲染架构配合评估）。
13. **Shell 集成扩展**
    - fish / PowerShell 的 OSC 133 + OSC 7 集成；当前仅 bash/zsh。
14. **会话录制与回放**
    - 录制终端输出（含时间戳/尺寸），用于演示、排障与审计；注意脱敏与加密存储。
15. **配置同步与备份**
    - 导出/导入连接、主题、快捷键为加密文件；可选 WebDAV/自建服务同步（默认关闭、端到端加密）。

### F-3 平台与生态

16. **Web 客户端 PWA 与协作边界**
    - 增加 manifest/service worker、移动端浏览器适配、只读分享模式（受限 token + 权限分级，如只读终端/仅文件）。
    - 多用户/多会话隔离模型设计（当前是单用户本地服务，若开放给局域网需先完成 P0-2 并补齐权限模型）。
17. **插件/脚本扩展**
    - 定义受限扩展接口（自定义命令、状态栏组件、文件处理器），优先选择沙箱可控的方式，避免任意代码默认执行。
18. **自动更新与诊断**
    - 桌面端可选自动更新检查（签名校验）；一键导出脱敏诊断包（日志、版本、环境信息），方便问题反馈。
19. **移动端体验**
    - Android 外接键盘快捷键、分屏/悬浮窗适配、手势选择优化；BLE/串口连接配置记忆与快速切换。
20. **AI 辅助（可选、默认关闭）**
    - 基于终端选中内容的命令解释/错误诊断/命令生成；明确隐私开关，敏感输出不默认上传，接口可配置本地模型或自建端点。

---

## 5. 建议迭代顺序

| 阶段 | 内容 | 完成标志 |
|------|------|----------|
| 第 1 批 | P0-1、P0-2 | SSH 校验与 Web 认证有测试覆盖，文档更新 |
| 第 2 批 | P0-3、P0-4 | 凭据不再明文下发，路径边界有测试 |
| 第 3 批 | P1-1、P1-6、D-1 | panic 收敛、核心测试补齐、文档一致 |
| 第 4 批 | P1-2、P1-3、P1-4、P1-5、CI-1 | 性能/重复代码/CI 完成 |
| 第 5 批起 | F-1 逐项 | 每项独立提交并通过全部检查 |
| 后续 | F-2 / F-3 | 按用户反馈排优先级 |

每完成一项，可在本文件对应条目前标注 `[x]` 并补充简短实现说明（涉及文件、测试方式、遗留问题）。

---

## 6. 第二轮检视（v1.2.7 之后）

> 本节的验收同样遵循第 0 节检查命令；涉及 `flutter/rust/src/api/**` 时同步 FRB 绑定与 `web_json_codec.dart`。

### R2-1 Web 轮询传输优化（性能优先）

- **现状**：
  - `crates/rsterm-server/src/http.rs` 每个响应均为 `Connection: close`。
  - `flutter/lib/src/app/bridge_web.dart` 每次 `tick()` 都要发起一次 `POST /api/rpc`（`webPoll`）；活跃终端在 `app_controller.dart` 中约 16ms 轮询一次，即每标签页约 60 请求/秒，且每次请求都会新建 TCP 连接并触发服务端 `thread::spawn`。
- **目标**：
  1. 实现 HTTP/1.1 keep-alive，或让 `bridge_web` 复用持久连接；
  2. 将 `webPoll` 升级为长轮询（有变更或超时才返回），进一步可评估 SSE / WebSocket；
  3. 前端轮询间隔按活跃输出自适应，空闲时进一步退避；
  4. 保留现有增量 delta 契约与 `web_bridge_contract_test.dart` / Web 相关测试兼容。
- **涉及文件**：`crates/rsterm-server/src/{main.rs,http.rs,rpc.rs,state.rs}`、`flutter/lib/src/app/{bridge_web.dart,app_controller.dart}`、相关测试。
- **验收标准**：
  - 提供改造前后活跃轮询的请求数/连接数/CPU 对比数据（简单基准即可）；
  - 空闲与活跃场景均有测试覆盖；多客户端游标互相不干扰；
  - 现有取消、断开恢复与增量帧逻辑不回归。

### R2-2 Engine 锁治理与 panic 中毒防护

- **现状**：
  - `flutter/rust/src/api/engine.rs` 仍是 `OnceLock<Arc<Mutex<State>>>` 全局单锁；`flutter/rust` 中约 154 处 `.lock().unwrap()`，全仓库非测试路径约 195 处 `unwrap()/expect()`。
  - 持有全局锁期间若发生 panic 会导致锁中毒，后续所有 `.lock().unwrap()` 持续 panic。
- **目标**：
  1. 在入口层提供安全锁获取 helper：遇到中毒时记录日志并恢复（或返回可控错误），优先消除 Engine 侧 `.lock().unwrap()`；
  2. 将长耗时工作移出全局锁：大文本页读取/保存、搜索、高亮调度、文件枚举、SFTP/传输准备、数据库序列化等；
  3. 评估按领域拆分状态或改用 `RwLock`（会话/配置持久化/编辑器），减少 UI 轮询与后台任务互相阻塞；
  4. 用多会话 + 200 MiB 日志 + 高频高亮查询场景评估锁等待与帧延迟。
- **验收标准**：
  - 目标路径锁中毒后可恢复或返回错误，新增注入测试；
  - 非测试路径 `unwrap/expect` 明显减少，Clippy 无告警；
  - 行为与现有测试一致，提供锁持有时间/延迟的简单测量结果。

### R2-3 凭据系统收尾（安全）

- **现状**：
  - `crates/rsterm-data/src/persist/secret_backend.rs` 的 `SystemKeyringBackend` 仍为 stub；
  - 未开启数据库加密时，连接/用户/SSH 密钥凭据仍存于 `app.db` 明文；
  - 数据库加密自动解锁依赖与 `app.db` 同目录的 `db.key`；尚无关闭自动解锁的选项（`docs/architecture.md` 已标注为后续项）；
  - `host_keys.rs` 写入 `known_hosts` 时的文件/目录权限与并发写保护值得核查。
- **目标**：
  1. 接入系统 keyring（Linux Secret Service、Windows Credential Manager、Android Keystore），实现保存口令/自动解锁密钥的迁移或降级策略；
  2. 设置中增加“关闭自动解锁密钥，每次启动输入口令”的选项；
  3. 明确并校验新创建的 `.ssh` / `known_hosts` 权限（如 0600/0700），并考虑并发写入时的文件锁或原子写入；
  4. 文档更新加密与凭据威胁模型。
- **验收标准**：
  - keyring 不可用时安全降级并提示，不阻断启动；
  - 自动解锁关闭后重启需输入口令，开启后行为保持兼容；
  - `known_hosts` 权限与并发写入有测试覆盖；加密/非加密数据库旧格式兼容。

### R2-4 高亮工作队列合并与内存上限

- **现状**：
  - `crates/rsterm-highlight/src/worker.rs` 使用无界 `mpsc::channel`，每次 `start()` 都把整页文本 `to_owned()` 入队；快速编辑/翻页会堆积很快被取消的任务与文本副本；
  - 达到 `MAX_HIGHLIGHT_SPANS = 250_000` 时静默停止并标记 `complete = true`，前端无法区分“完成”与“截断”。
- **目标**：
  1. 每个 `HighlightHandle` 只保留最新 revision 任务（合并旧任务），或在入队前检查取消状态并避免复制大文本；
  2. 队列改为有界/每页单槽位，保证内存上限可预测；
  3. `HighlightSnapshot` 增加 `truncated` 状态并在编辑器侧按需提示或支持扩大上限；
  4. 保持分词运行期间不阻塞 UI、增量发布与取消语义不变。
- **涉及文件**：`crates/rsterm-highlight/src/{worker.rs,lib.rs}`、`flutter/rust/src/api/engine/**`、编辑器高亮调用方与测试。
- **验收标准**：
  - 新增高频 revision 切换测试，证明队列/缓存不无限增长；
  - 截断场景有明确返回字段与测试；
  - 现有高亮测试与编辑器测试通过。

### R2-5 主机密钥确认流程取消与超时清理

- **现状**：`create_engine` 注册的 prompt 回调在 SSH 工作线程中阻塞等待，最长 120 秒；若会话已关闭或 UI 未处理，prompt 可能残留到超时。`set_prompt_handler` 为进程级 `OnceLock`，首个 Engine 注册生效。
- **目标**：
  1. 关闭会话/取消连接时移除对应 pending prompt 并通知等待线程尽快退出；
  2. 超时时间可配置且超时后清理 pending 条目；
  3. 评估多 Engine/测试场景下的 handler 可替换或隔离方式（至少保证测试可控）。
- **验收标准**：新增“等待中关闭会话”“超时后无残留 prompt”“拒绝/接受均清理”测试；并发未知主机连接不互相覆盖/泄漏。

### R2-6 更新检查隐私开关与离线策略

- **现状**：`flutter/lib/src/app/shell.dart` 启动后自动请求 GitHub API，无用户开关；`update_checker.dart` 已有超时与手动检查。
- **目标**：
  1. 设置中增加“启动时检查更新”开关（并明确默认值与说明）；
  2. 离线/请求失败保持静默，不阻塞启动，不重复弹窗；
  3. 若未来支持自动下载安装包，必须增加 HTTPS、签名/哈希校验与显式确认。
- **验收标准**：开关持久化并有测试；关闭后启动不发请求；手动检查仍可用。

### R2-7 HTTP 响应正确性与细节

- **现状**：`serve_static` 对 `HEAD` 请求仍写出 body；`read_request` 固定单请求模型；错误响应/头部细节可顺手核查。
- **目标**：`HEAD` 只返回头部与正确的 `Content-Length`；保持 `Connection: close` 兼容（在 R2-1 改造前）；确认错误响应 JSON/文本 content-type 与状态码一致。
- **验收标准**：新增 `HEAD` 与关键状态码测试。

### R2-8 数据库写入去抖评估

- **现状**：`Persist::batch` 已合并批量写入，但单次变更仍整体序列化（并可能加密）落盘，高频偏好/连接字段更新存在写放大。
- **目标**：评估脏标记 + 短延迟合并落盘，退出/关键变更强制 flush；保证崩溃一致性与现有加密格式兼容（或提供迁移）。
- **验收标准**：高频单条写入基准有明显改善；断电/异常退出语义明确并有测试；旧数据库正常打开。

### R2-9 第二轮测试补齐

- 新增/加强：
  - Web 增量轮询 delta 正确性（多客户端、会话关闭、事件游标、长轮询/keep-alive）；
  - 高亮队列合并/取消/截断；
  - 主机密钥 prompt 取消、超时与并发；
  - 更新检查开关与离线行为；
  - `known_hosts` 权限与并发写入；
  - Flutter 关键交互集成/ widget 测试（终端输入、分屏/布局、文件操作、快捷键）逐步补齐。
- **验收标准**：CI 稳定，无真实外网/真实 `~/.ssh` 依赖，无 flaky。

### 第二轮建议的新功能优先级（对应第 4 节尚未完成项）

1. **ProxyJump 真正执行 + SSH 端口转发（-L/-R/-D）**：已完成——支持多级跳板（已保存连接名或 `[user@]host[:port]`）、本地/远程/SOCKS5 转发，连接编辑器与 schema v7 持久化，`~/.ssh/config` 导入保留 ProxyJump。
2. **SFTP 传输断点续传与并行队列**：已完成——`.rsterm-part` 偏移续写、重试目标映射、多文件/目录最多 4 路并发与 SFTP 并发调度。
3. **会话与布局恢复（tmux-like）**：恢复连接、分屏/标签与工作目录。
4. **文件管理器增强**：压缩包浏览/解压、快速预览、批量重命名。
5. **终端能力补齐**：fish / PowerShell 的 OSC 133 + OSC 7 集成、Sixel / Kitty 图像协议（先评估内存与帧率）。
6. **命令面板与分屏/广播输入**：广播输入需显式开关与危险提示。
7. **更多语言、PWA 与只读分享模式**：只读分享需配合权限分级，不复用当前全能 token。

### 第二轮建议迭代顺序

| 阶段 | 内容 | 完成标志 |
|------|------|----------|
| 第 1 批 | R2-1、R2-2、R2-3 | Web 传输请求数/延迟下降；锁中毒可控且长操作不阻塞；keyring 与自动解锁选项可用 |
| 第 2 批 | R2-4、R2-5、R2-6 | 高亮队列有界可截断提示；prompt 可取消无残留；更新检查可关闭 |
| 第 3 批 | R2-7、R2-8、R2-9 | HTTP 细节修正、DB 写放大评估、关键测试补齐 |
| 后续 | 第二轮新功能优先级 1→7 | 每项独立提交并通过全部检查 |
