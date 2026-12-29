---
name: RsTerminal Workflow
description: Use for any task in the RsTerminal repository (implementation, code review, documentation, commits, PRs, branch sync, releases). Enforces the repository's Rust-core/Flutter-projection architecture, verification gates, docs/issue conventions, release/branch habits, and current 1.3.3 handoff context.
---

# RsTerminal 开发与交付操作指南

本 skill 适用于 `/home/dwh/code/rust/rsterm` 仓库中的开发、检视、文档、提交、PR 与发布工作。先读本文件，再按需阅读 `docs/iteration-workflow.md`、`docs/development.md`、`docs/architecture.md`、`docs/testing.md`、`docs/features.md`、`docs/roadmap.md`、`docs/security-model.md`、`docs/protocols.md` 与 `docs/release-process.md`。

## 0. 协作原则与用户习惯

- 用户只要求评估/检视/梳理时：只读分析，不改业务代码；如用户明确要求“写入文档”，只改对应文档并保留待审阅状态，不擅自提交/推送。
- 只有用户明确要求时才执行 `git push`、创建/合并 PR、打 tag、创建 GitHub Release。默认只做本地 commit（甚至保持未提交，取决于用户要求）。
- 用户要求“提交”时：先跑完整验证门禁，再按特性拆分 Conventional Commits；提交后汇报 commit hash、测试结果、变更摘要与未验证平台。不得声称未验证的 Windows/IME/真实 SSH/Android 设备结果已验证。
- 用户偏好：直接汇报结论、根因/证据、改动、验证、提交；问题按风险/价值排优先级；涉及范围、发布策略、治理规则变更等不确定点时先给出选项/问题让用户决定，不偷偷扩 scope。
- CHANGELOG 风格：保持简洁，按主题归纳用户可见变化，每条 1–2 句；避免逐文件、逐测试或大段实现细节，Release notes 直接复用精炼后的 CHANGELOG。
- 用户可见文案：设置描述、提示和用户文档要面向最终用户、简洁说明作用与收益；不要暴露 Rust/ANSI/SQLite/BEL/SGR/内部协议/API/缓存等实现细节，技术细节留在架构与开发文档。
- 版本递增习惯：只要前一个版本已成功发布且无异常，后续改动默认将小版本号（patch）+1 并**仅做本地提交**（不 push、不打 tag、不发布）；+1 后主动告知用户当前版本号。若用户随后指定了其他版本号，则改为用户指定的版本号并 amend 对应的版本提交。
- 不要手工修改生成文件：`flutter/lib/src/rust/**`、`flutter/rust/src/frb_generated.rs`、`flutter/lib/src/app/web_json_codec.dart`。通过代码生成工具重新生成并一起提交。
- 文档中不写个人绝对路径、密钥、token；测试不访问真实外网、真实 SSH 主机或真实 `~/.ssh`，使用临时目录/临时端口/可注入 mock。
- **版本归属**：当前 `VERSION=1.3.6`，1.3.5 及更早版本已发布。后续功能/修复/文档改进默认归入 **1.3.6**；升版本时使用 `./scripts/set-version.sh X.Y.Z` 同步 `VERSION`、Cargo workspace、Flutter pubspec，并更新 `CHANGELOG.md` 对应版本章节。未经用户明确要求不要打 tag 或发布；不要再把新改动混入已发布的 1.3.5 或更早 tag。

## 1. 架构边界与代码规范

- **Rust 是业务事实源**：`crates/rsterm-terminal`（VT/屏幕/自动着色）、`rsterm-highlight`（语法 token/配色源）、`rsterm-session-core`（会话/文件/编辑器状态）、`rsterm-connection`（PTY/SSH/SFTP/串口/BLE）、`rsterm-fs`、`rsterm-remote`、`rsterm-data`、`rsterm-platform`、`rsterm-logging`、`rsterm-server`，以及 `flutter/rust` 的 Engine API/DTO/FRB 边界。
- **Flutter 只做投影、交互与绘制**：`flutter/lib` 不复制业务状态机、不重跑本应由 Rust 完成的业务/正则/大批量计算。发现前端重复实现应在评审/问题计划中记录并优先下沉 Rust。
- **Rust/Flutter/Web/独立编辑器边界**：
  - API/DTO 改动：更新 `flutter/rust/src/api/types.rs`、对应 Engine 方法与 `dto.rs`；重新生成 FRB；运行 `scripts/generate_web_codec.py`；同步 `BridgeContract`、`bridge_io.dart`、`bridge_web.dart`、编辑器 IPC client/server/codec、`crates/rsterm-server/src/rpc.rs` 与契约测试。
  - 独立编辑器 IPC 与主 app 共用协议，不允许绕过 Engine 直接共享内存或数据库。
  - Web 服务端复用同一 Engine；`crates/rsterm-server` 只维护投影缓存、认证/HTTP 边界与 Web 传输格式。
- **安全默认值**：
  - 凭据明文只作为输入，UI DTO 只返回 `has_*` 标记；敏感类型 `Debug` 脱敏；密钥材料使用 `zeroize`。
  - 临时文件/目录使用私密权限（Unix 0700/0600），避免可预测路径/O_EXCL 竞争；不记录密钥。
  - Web 服务非回环绑定必须有 token；认证、Host/Origin、路径规范化与静态文件边界不能放松。
- **性能与并发**：
  - 阻塞/重活（大文件分页、搜索、高亮、SFTP、数据库、日志）不能在 Flutter UI isolate 或全局 Engine 锁内做大范围同步工作。
  - 大缓冲/队列/缓存必须有上限或取消/合并策略；避免“任一事件触发全部会话/整帧失效”。
  - 终端光标闪烁/选择/滚动/历史输出不能触发全量重算；共享数据的解析/缓存尽量放在 Rust 并随状态保存。
  - 不盲目加依赖；新增依赖需说明用途并同步 `Cargo.lock`/pubspec lock，遵循 `cargo deny` 与第三方声明检查。
- **文档与代码同步**：行为/架构/安全/默认值变化时同步更新 `docs/architecture.md`、相关 `docs/use-cases.md`、`docs/security-model.md`、`docs/protocols.md`、`docs/testing.md`、`docs/features.md`、`docs/roadmap.md`、`CHANGELOG.md`，用户可见中文/英文文案同步 `flutter/assets/locales/en.yml` 与 `zh-CN.yml`。

## 2. 标准工作流程

1. **确认现场**：`git status --short`、`git log -5 --oneline --decorate`、当前分支/远端差异；阅读相关文档与源码，确认是否已有用户未提交改动（不能误覆盖/误暂存）。
2. **定位与方案**：先查根因与证据（文件/行号/测试），区分事实与推测；涉及多个方案/较大风险时列出风险、收益、工作量、拆分步骤，等待用户选择；用户只要求检视时不改业务代码。
3. **实现**：优先 Rust 核心与可测试边界；按最小改动、兼容旧数据/旧绑定/旧 Web 契约；补回归测试；同步文档/文案；不要顺手做无关大重构。
4. **验证**：运行完整门禁（见第 3 节）；涉及共享 API/核心状态必须跑全量 workspace 与 Flutter 全量测试，不能用部分测试替代。
5. **提交**：按特性拆分提交，遵循 Conventional Commits（`fix:`/`feat:`/`refactor:`/`perf:`/`docs:`/`chore:`/`ci:`/`test:`）；仓库文档要求 DCO `Signed-off-by`，后续提交使用 `git commit -s`（不要大面积压制 Clippy 或跳过 hook）。提交前 `git diff --check`、`git status --short`；用户要求提交才提交，默认不 push/tag。
6. **发布/PR**：只有用户明确要求时执行；按第 6 节流程并实时用 `gh`/`git` 验证状态，不凭记忆假设。
7. **汇报**：结论/根因、关键改动、验证命令与结果、commit hash/PR/发布状态、未完成/待用户决策项、任何未验证平台说明；不要夸大实际验证范围。

### 检视/评审模式补充

- 用户问“检视/评审/是否有问题”时：只读代码与文档（可只读 `gh` 检查 PR/规则/CI），不修改业务代码；若要求写入文档，则新增问题到 `docs/roadmap.md` 并同步修正明显失实文档。
- 新问题遵循 `docs/roadmap.md` 规则：沿用下一个 `ISSUE-NNN` 编号；先查重，已有 `R2-*`/`R3-*`/`R4-*`/`ISSUE-*` 不重复建项；活跃条目保持简洁（状态/优先级/目标/验收），长证据只在需要时归档到 `docs/archive/`。优先级要克制准确，核心业务/安全/架构边界问题才列 P0/P1，低收益优化列 P2。
- 验收通过后将用户能力压缩写入 `docs/features.md`，从 `docs/roadmap.md` 移除；必要过程摘要按版本压缩到 `docs/archive/`；未验证通过前不要标 `已完成`。
- 背景/临时发现也可交给子终端做只读检视，但在主流程汇总、核对 diff 并保持文档只改 `docs/` 的方案。

## 3. 验证门禁与命令

Rust 侧（提交前至少）：

```bash
cargo fmt --all -- --check
cargo check --workspace --all-targets
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps
```

Flutter/Web 侧：

```bash
# 当前环境常用容器（带 pub 缓存挂载）
docker run --rm \
  -v "$PWD:/work" \
  -v "$HOME/docker/flutter-rust-env/caches/pub:/home/dev/.pub-cache" \
  -e PUB_CACHE=/home/dev/.pub-cache \
  -w /work/flutter flutter-rust-env:ubuntu24.04 \
  bash -lc 'flutter --no-version-check analyze && flutter --no-version-check test'

python3 scripts/generate_web_codec.py --check
bash scripts/check-version.sh [vX.Y.Z]
bash -n crates/rsterm-remote/src/agent.sh
```

额外注意：

- `scripts/generate_web_codec.py` 在无 `dart` 的宿主机上不会格式化生成结果；在提交前用容器内 `dart format lib/src/app/web_json_codec.dart` 保持格式与 CI `--check` 一致。
- 修改 `flutter/rust/src/api/**` 后必须重新生成 FRB。当前可用离线容器命令（需要把宿主机的 `cargo-expand` 与 Cargo 缓存/config 挂载进容器；`--network none` 避免 `flutter --version` 的 git fetch 挂起）：

```bash
docker run --rm --network none \
  -v "$PWD:/work" \
  -v "$HOME/.cargo/bin/cargo-expand:/home/dev/.cargo/bin/cargo-expand:ro" \
  -v "$HOME/.cargo/config.toml:/home/dev/.cargo/config.toml:ro" \
  -v "$HOME/.cargo/registry:/home/dev/.cargo/registry" \
  -v "$HOME/.cargo/git:/home/dev/.cargo/git" \
  -v "$HOME/docker/flutter-rust-env/caches/pub:/home/dev/.pub-cache" \
  -e PUB_CACHE=/home/dev/.pub-cache -e CARGO_NET_OFFLINE=true \
  -w /work/flutter flutter-rust-env:ubuntu24.04 \
  bash -lc 'flutter_rust_bridge_codegen generate --no-deps-check'

python3 scripts/generate_web_codec.py
```

- 生成后的 `flutter/lib/src/rust/frb_generated.dart` 可能因方法插入导致大段 diff（函数 ID 位移），这是 FRB 正常生成结果，不要手改；只提交工具输出。必须确认 `stem: 'rust_lib_rsterm'` 且 `ioDirectory` 不为 `UNKNOWN`：FRB 依赖 `cargo metadata` 推导库名，离线缓存不完整时会静默回退 `UNKNOWN`（1.3.2/1.3.3 曾因此启动时找不到 `UNKNOWN.dll`/`libUNKNOWN.so`，进程无窗口）；`flutter/test/frb_loader_config_test.dart` 会拦截。
- 涉及共享 API/核心状态时，Rust workspace 全量测试与 Flutter 全量测试都必须接受；不要只跑新增测试。涉及真实平台/外部环境无法本地验证时在汇报中明确说明。
- `flutter` 命令一律带 `--no-version-check`，避免容器网络阻塞。

## 4. 文档、问题登记与 ADR

### 4.1 文档维护规则（ADR-0010）

- **三类活跃文档分工**：
  - `docs/features.md`：只记已实现能力，按“大特性 → 子特性”组织并标注首次版本；不保留提交哈希、测试函数名、验收过程或长篇进展日志。
  - `docs/roadmap.md`：唯一活跃计划入口，只维护未完成的计划功能与缺陷/工程修复任务（优先级/状态/目标/验收摘要）；新问题用 `ISSUE-NNN` 递增，历史编号不复用。
  - `docs/archive/`：只读历史归档，按版本/主题压缩保存旧检视、验收与发布摘要；不再作为活跃事实源。完成项从 roadmap 移除后，用户能力压缩进 features，过程记录必要时归档。
- **过程文档简化**：`docs/iteration-workflow.md` 等过程规范保留协作规则，但不承载版本进度日志；版本迭代完成后把结果归纳进 `features.md` 或 `archive/`，避免 `iteration-plan` 式无限膨胀。
- **文档类型与索引**：保持 `docs/README.md` 与用户手册双语索引同步；已有类型包括架构、用例、安全模型、协议、性能、术语、测试、开发、UI、发布、ADR；用户文档包括安装、快速开始、配置参考、数据备份、权限、快捷键、FAQ、已知限制、平台支持、排障、无障碍。新增文档即使暂不能完整填写，也先建页面与索引占位，避免断链。
- **语言分工**：公开/用户文档英文为主并维护 `docs/user-guide/zh-CN/` 中文镜像；内部功能清单、路线图、架构/安全/协议/性能等工程文档使用中文。标识符与命令保持原样。
- **决策与同步**：架构/流程/安全默认值/难以回退的设计变化更新 `docs/architecture.md`/`security-model.md`/`protocols.md`/`use-cases.md` 等对应文档，重大决策新增 `docs/adr/NNNN-*.md` 并更新 `docs/adr/README.md`；文档修改尽量与代码改动同轮完成，不能保留与实现矛盾的过度声明（见 `R4-12`）。
- **验证**：每次文档结构调整后检查全仓 Markdown 相对链接、中英文索引/locale 对齐、`git diff --check`；用户要求先审阅时文档修改保持未提交。文档变更单独使用 `docs:` commit（带 `Signed-off-by`），不夹带业务代码；未经要求不 push。
- **用户文档与 CHANGELOG**：用户手册双语、locale（`flutter/assets/locales/en.yml`、`zh-CN.yml`）同步；`CHANGELOG.md` 条目只写在当前 `VERSION` 对应章节，保持简洁、面向最终用户，不写个人绝对路径或密钥。

## 5. 当前状态与计划入口（续作时先读）

- 当前已发布版本：`v1.3.5`；当前开发版本：`1.3.6`（未打 tag/未发布，等用户明确指令后再打 tag）。
- **活跃功能与修复计划唯一入口**：`docs/roadmap.md`；**已实现功能清单**：`docs/features.md`；**历史检视/验收摘要**：`docs/archive/`；**文档索引**：`docs/README.md`。
- 历史基线：v1.3.2/v1.3.4 检视中的主要问题已在 1.3.3–1.3.6 修复或转入 roadmap；实现前请以 `roadmap.md` 与代码现状为准，不要沿用旧快照状态。
- 1.3.5 已发布并设为 GitHub Latest（14 个资产，无 GPG `.asc` 签名）；1.3.2/1.3.3 保留中英文“请勿下载”警告。
- 1.3.6 已包含：会话主机来自连接配置的说明、CI Android debug APK 内容校验与发布资产模式修复、Gradle/Kotlin/AGP 依赖升级；等待用户要求再创建 `v1.3.6` tag。

## 6. Git / PR / 分支 / 发布操作习惯

仓库：`DingWH03/rsTerminal`（本地 remote `origin`）。分支角色：

- `develop`：日常集成；`RC`：发布候选（PR from develop）；`master`：可发布主干（PR from RC）；`v*` tag：仅 master 上创建并推送触发 Release workflow。
- 当前三分支在 1.3.2 发布后同步到完全相同的 tree（历史快照：develop `2a8b2d8`、RC `033970a`、master `fdc9e17`，tree `d60a245...`；PR #59/#60/#61 为 actions 依赖升级，使用 squash 合并；#62/#63 为分支同步 PR）。后续任何分支变更后，用如下命令验证三分支内容一致：

```bash
git fetch origin
for ref in origin/develop origin/RC origin/master; do
  printf '%s ' "$ref"; git rev-parse "$ref^{tree}";
done
```

- 分支保护/ruleset 现状：所有关键分支与 tag 受保护，RC/Master 要求 PR、review/code owner 等，Release Tag 有创建/更新/线性历史限制；管理员账号有 bypass，实际合并可能依赖 `--admin`。这不是放松质量标准：CI/本地门禁仍需跑，是否绕过 review/线性历史等按用户指令并在文档 `ISSUE-003` 里持续治理。当前 `gh` 账号具备 admin 权限，可创建/强合 PR、push tag/创建 Release；只在用户明确授权时操作。
- 用户要求“强合/同步”时的原有习惯：
  - 功能/修复 PR：通常 PR 到 `develop`（依赖 Dependabot PR 有时直接到 master，已观察到 Dependabot 用 squash 合并，release promotion 用 merge commit）。
  - 发布晋升：`develop → RC` PR 标题沿用 `Develop`；`RC → master` 标题沿用 `RcX.Y.Z`；用户明确要求强合时用 `gh pr merge <n> --merge --admin`（或依赖 PR 的 `--squash --admin`），不要擅自改历史。
  - 保持 develop/RC/master 一致：master 新增改动后同步到 develop（例如 `git merge --no-ff origin/master -m "merge: 同步 master 到 develop"` 并 push），再创建 `develop → RC` PR 和必要时的 `RC → master` 同步 PR；最后核对三个 tree hash 相同。
  - 发布：先确认 `VERSION`/`CHANGELOG`/`scripts/check-version.sh vX.Y.Z`，完成门禁；在 master 上创建并 push `vX.Y.Z` tag（`git tag -a vX.Y.Z -m "RsTerminal vX.Y.Z"`，push 后 Release workflow 触发）；监控 `gh run list --workflow Release`，workflow 成功只代表已创建 **draft** Release，不要提前声称已发布。
  - Draft 发布流程：Release workflow 使用 `draft: true`，先把构建产物、`SHA256SUMS` 和 CHANGELOG 发布说明放进草稿；全部 job 通过后用 `gh release view vX.Y.Z --json isDraft,assets,body` 核对资产数量/名称/说明，确认无误后执行 `gh release edit vX.Y.Z --draft=false --latest`，再次验证 `isDraft=false`、`publishedAt` 存在且成为 Latest。草稿对普通访问者不可见，不算已发布。
  - 运行时冒烟只在 Release 开启：`release.yml` 传入 `run_smoke: true`，覆盖 Linux bundle/tarball/AppImage/deb、Windows bundle/portable zip/installer、Web tarball/AppImage；脚本为 `scripts/smoke-linux-desktop.sh`、`scripts/smoke-web.sh`、`scripts/smoke-windows.ps1`。develop/RC/master 门禁不需要重复运行这些冒烟。
  - 当前 Release workflow 使用 Android secrets（`ANDROID_KEYSTORE_BASE64` 等已配置）与可选 GPG secrets（未配置时发布无 `.asc` 签名并告警）；`download-artifact`/`upload-artifact` 已同步新版本；发布后检查 assets/SHA256SUMS/签名说明与 `docs/release-process.md` 一致。
  - 坏版本处理：已发布版本发现严重问题且需保留历史时，不删除资产，先在对应 GitHub Release 顶部加中英文“请勿下载”警告，再发布修复版本并设为 Latest。
  - 当前 1.3.2 快照：tag `v1.3.2` 已推送，Release run `52338596968` 当时仍在进行构建阶段（Linux/deb 已过、Windows/Android 尚在进行，GitHub Release 尚未出现）；继续之前先用 `gh run view 52338596968` 和 `gh release view v1.3.2` 查实时状态，不要把该快照当永久事实。

## 7. 当前会话上下文/待办交接

- 用户偏好中文沟通；汇报简洁，给出结论/根因、改动、验证、commit/PR/发布状态，不夸大未验证平台。
- 当前分支内容：`master` 为 1.3.6 开发线最新（含 CI 修复与依赖升级），版本号已更新为 `1.3.6`；未经用户明确要求不要打 tag/发布。
- 后续计划工作先读 `docs/roadmap.md` 与 `docs/features.md`；新增文档/链接需同步 `docs/README.md`、用户手册双语索引，并运行文档相对链接检查。
- 历史旧路径说明：`docs/iteration-plan.md`、`docs/iteration-history.md`、`docs/feature-roadmap.md` 已删除；历史摘要见 `docs/archive/`，需要原始过程可在 Git 历史中检索。
- 文档提交单独作为 `docs:` commit（带 `Signed-off-by`），不要夹带业务代码；未经要求不要 push 本地文档提交。
