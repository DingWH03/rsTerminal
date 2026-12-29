# rsTerminal 迭代历史与归档

本文档归档已完成任务、已转移编号与历史轮次记录；**活跃问题**统一在 [iteration-plan.md](iteration-plan.md) 维护，新功能候选见 [feature-roadmap.md](feature-roadmap.md)。

## 1. 历史沿革

| 阶段 | 结果摘要 |
|------|----------|
| 第一轮检视（至 v1.2.7） | P0/P1/D/CI 项基本落地；F-1 已交付 SSH agent/config 导入、终端搜索、OSC 8/52/多行粘贴确认、主题/字体导入；`P1-1` 部分完成，剩余转入活跃计划 |
| 第二轮检视（v1.2.7） | `R2-1` Web keep-alive/长轮询、`R2-4` 高亮单槽位与截断提示、`R2-6` 更新检查开关、`R2-7` HTTP HEAD 修正已落地；其余转入活跃计划 |
| 第三轮检视与独立检视（v1.2.8） | 发现项已登记为活跃计划 `R3-1`～`R3-11`、`R4-1`～`R4-12`（后续实现/验收进展与状态以 [iteration-plan.md](iteration-plan.md) 为准） |
| 深度检视（v1.3.2，基线 `eda8020`） | 复核 `d637b1b..eda8020`（重点 `d0e3324`/`805108a`/`eda8020`）及架构/文档一致性：新增活跃问题 `ISSUE-001`～`ISSUE-007`（终端帧失效粒度、编辑器前端整页工作与正则漂移、分支保护/DCO/发布治理、Web 帧编码克隆开销、诊断日志重复实现、Web selectionText 漂移、网格预览 N+1 预取）；同步修正 `docs/architecture.md`、Web 诊断用户说明、`docs/testing.md` 矩阵与 `docs/feature-roadmap.md` 版本标注；本轮未改业务代码 |
| 1.3.4 验收归档 | 用户复核 14 个待验收项后确认验收通过并归档 `R3-2`、`R4-10`、`ISSUE-002`；其余 11 项保留待验收，FRB 启动回归修复登记为 `ISSUE-008` |

## 2. 已完成与转移索引

| 编号 | 结果 | 提交 / 说明 | 当前去向 |
|------|------|-------------|----------|
| P0-1 | 已完成 | `cb69726` SSH 主机密钥策略 | 已归档 |
| P0-2 | 已完成 | `18e403d`、`80d960b` Web 认证与请求边界 | 已归档；新增边界见 R3-8/R4-7 |
| P0-3 | 已完成 | `9b6c56c` 凭据 DTO 收敛/脱敏 | 已归档；keyring/自动解锁见 R2-3 |
| P0-4 | 已完成 | `1e12206` 文件路径边界与编辑器 IPC 校验 | 已归档；后续见 R4-3/R4-4 |
| P1-1 | 部分完成，转活跃 | `86c92a3` 序列化错误处理/panic hook/部分锁恢复 | 剩余见 R2-2/R3-7/R4-1/R4-5 |
| P1-2 | 已完成（首轮范围） | `a45660f` 服务端空闲轮询与缓存刷新优化 | 已归档；Engine 锁治理见 R2-2/R4-5 |
| P1-3 | 已完成（首轮范围） | `4997be6` `Persist::batch` 单次落盘/fsync | 已归档；失败/原子性加固见 R4-1 |
| P1-4 | 已完成（首轮范围） | `a114656` Web codec 生成与 Bridge 契约 | 已归档；环境无关门禁见 R4-8 |
| P1-5 | 已完成（首轮范围） | `314c4f9` 拆分首批超大文件 | 已归档；后续拆分见 R4-8/R4-11 |
| P1-6 | 已完成（首轮范围） | `27beea9` 关键路径测试补齐 | 已归档；持续补齐见 R2-9/R4-11 |
| D-1 | 已完成（首轮范围） | `225ea11` 文档一致性与个人路径清理 | 已归档；新文档一致性问题见 R4-12 |
| CI-1 | 已完成（首轮范围） | `7329e15` Actions 固定 SHA/缓存/cargo deny/Web codec 检查 | 已归档；后续见 R4-9 |
| F-1 | 部分交付 | `6f5b4de`、`4351453`、`bcea795`、`e4d477e` 等 | 候选见 feature-roadmap.md |
| R2-1 | 已完成 | HTTP/1.1 keep-alive + `webPoll` 长轮询 + generation 唤醒 | 已归档；资源/唤醒模型见 R3-5 |
| R2-4 | 已完成 | 高亮每页单槽位合并与截断提示 | 已归档；并发竞争修复见 R3-3 |
| R2-5 | 已并入活跃项 | 主机密钥确认取消/超时/handler 可注入 | 由 R3-6 扩展跟踪 |
| R2-6 | 已完成 | 启动检查更新开关与离线行为 | 已归档；URL/默认联网策略见 R3-9 |
| R2-7 | 已完成 | `HEAD` 保留 `Content-Length` 不发 body | 已归档；Cookie/认证边界见 R3-8 |
| R3-2 | 已完成 | `cfb9009` ProxyJump 跳板认证隔离与已保存连接选择（1.3.4 验收通过） | 已归档；详见第 6 节 |
| R4-10 | 已完成 | `60a5dba` 开源治理、用户手册与发布文档（1.3.4 验收通过） | 已归档；剩余 GitHub Secrets/真实 Release 为发布运维确认，详见第 6 节 |
| ISSUE-002 | 已完成 | `22a11a3` 大文本编辑器增量指标/折行、Rust 搜索高亮与增量编辑同步（1.3.4 验收通过） | 已归档；200 MiB 正式基准转 `R4-11`，详见第 6 节 |

> 仍需推进的 `R2-2`、`R2-3`、`R2-8`、`R2-9`、`R3-*`、`R4-*` 以及未验收的 `ISSUE-*` 保留在活跃计划中，不在此重复。

## 3. 第一轮检视详细记录（归档）

> 以下保留当时的验收草案与背景，便于追溯历史决策；当前是否仍需处理以 [iteration-plan.md](iteration-plan.md) 为准。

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

## 4. 第二轮已完成 / 转移条目原文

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

## 5. 历史迭代顺序（已由活跃计划取代）

### 第一轮建议顺序

| 阶段 | 内容 | 完成标志 |
|------|------|----------|
| 第 1 批 | P0-1、P0-2 | SSH 校验与 Web 认证有测试覆盖，文档更新 |
| 第 2 批 | P0-3、P0-4 | 凭据不再明文下发，路径边界有测试 |
| 第 3 批 | P1-1、P1-6、D-1 | panic 收敛、核心测试补齐、文档一致 |
| 第 4 批 | P1-2、P1-3、P1-4、P1-5、CI-1 | 性能/重复代码/CI 完成 |
| 第 5 批起 | F-1 逐项 | 每项独立提交并通过全部检查 |
| 后续 | F-2 / F-3 | 按用户反馈排优先级 |

### 第二轮建议迭代顺序

| 阶段 | 内容 | 完成标志 |
|------|------|----------|
| 第 1 批 | R2-1、R2-2、R2-3 | Web 传输请求数/延迟下降；锁中毒可控且长操作不阻塞；keyring 与自动解锁选项可用 |
| 第 2 批 | R2-4、R2-5、R2-6 | 高亮队列有界可截断提示；prompt 可取消无残留；更新检查可关闭 |
| 第 3 批 | R2-7、R2-8、R2-9 | HTTP 细节修正、DB 写放大评估、关键测试补齐 |
| 后续 | 第二轮新功能优先级 1→7 | 每项独立提交并通过全部检查 |

---

> 第三轮与独立检视原建议顺序已合并到 [iteration-plan.md](iteration-plan.md) 第 3 节。

## 6. 1.3.4 验收归档

2026-12-29 用户复核 14 个待验收项后，确认验收通过并归档以下 3 项；其余 11 项继续保留在 [iteration-plan.md](iteration-plan.md) 的待验收状态（`ISSUE-008` 另待 Windows 实机启动验收）。

| 编号 | 验收结论 | 实现/提交 | 验证与遗留限制 |
|------|----------|-----------|----------------|
| R3-2 | 验收通过并归档 | `cfb9009` 修复 ProxyJump 跳板认证隔离并限制编辑器选择已保存连接 | Rust 单测与 Flutter widget 测试通过；不依赖真实 SSH 主机；裸地址、`none`、SSH config 别名与循环校验已覆盖 |
| R4-10 | 验收通过并归档 | `60a5dba` 补齐开源治理文件、Issue/PR 模板、中英文用户手册与发布文档；后续关于页/权限页/opt-in 文案与测试同步完成 | 相对链接、locale 对齐、关于页/权限页/更新提示测试通过；维护者导入 GitHub Android Secrets 并执行一次真实 Release 验收作为发布运维后续确认 |
| ISSUE-002 | 验收通过并归档 | `22a11a3` 新增 `EditorPageMetrics`/`EditorWrapMetrics` 增量更新、Rust `files_text_apply_edit`/`files_text_search_highlights` 与防抖增量同步 | 512 KiB 单键扫描 136 code units/约 173 µs 的本地 Dart VM 记录、`ENGINE-FILES-03`、虚拟编辑器/行号/滚动条/高亮测试与全量门禁通过；200 MiB/跨端正式基准由 `R4-11` 继续跟踪 |
