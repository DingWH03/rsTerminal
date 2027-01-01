# rsTerminal 迭代协作与交付规范

本文是 rsTerminal 每一轮迭代的标准作业流程，适用于维护者与 AI 协作开发。它把“需求评估 → 方案拍板 → 实现 → 验证 → 提交 → 打包 → 汇报”固化为可执行规范；分支模型与 Commit 类型细节见 [development.md](development.md)，架构边界见 [architecture.md](architecture.md)。

## 1. 总原则

1. **用户确认优先**：
   - 用户只要求评估、梳理或给方案时：只读代码和分析，不改代码，不提交。
   - 用户说“拍了板/按方案改”后才开始实现。
   - 用户明确说“先别提交/我慢慢测试”时：保持工作区改动未提交，不自行打包或推送；等用户明确要求再继续。
   - 用户要求“审阅文档后再提交”时：文档改动同样保持未提交，用户确认后才提交。
2. **Rust 负责业务与重活，Flutter 只做投影与交互**：
   - 文件分页、搜索、保存、SFTP 传输、SSH/连接状态、语法分词、监视采样、持久化放在 Rust。
   - Flutter 负责布局、绘制、输入、滚动、对话框和把 Rust 返回的 DTO 展示出来，不复制业务状态机。
3. **小步、可验证、可回滚**：
   - 一次迭代聚焦一个任务或紧密相关的一组任务；不顺手做无关大重构。
   - 每轮都要有对应验证；能写回归测试的修复必须补测试。
   - Commit 按特性拆分，提交粒度让用户能单独理解、单独回滚。
4. **兼容性与安全默认值**：
   - 不破坏既有公开 API、FRB 绑定、Web JSON 契约与旧数据库/偏好文件；必须变更时提供迁移与兼容解码。
   - 不新增不必要依赖；新增依赖需说明目的并同步锁文件。
   - 不写死密钥/令牌/个人路径；不使用 `#[allow(...)]` 大面积压制告警。
   - 测试不使用真实外网、真实 SSH 主机或真实 `~/.ssh`。
5. **文档随代码走**：
   - 架构/行为变化更新对应 `docs/architecture/*.md` 专题（总览 `architecture.md` 保持索引；必要时 ADR）；用户可见变化更新 `CHANGELOG.md`。
   - 同步更新中英文 locale；文档与基准版本以仓库 `VERSION` 为准。

## 2. 标准迭代流水线

| 阶段 | 输入 | 主要动作 | 门禁/产物 |
|------|------|----------|-----------|
| 1. 需求与根因分析 | 用户反馈、日志、报错现象 | 读相关代码与提交历史；复现或定位根因；区分确认事实与猜测 | 能解释“为什么”再动手；无法复现时说明限制 |
| 2. 方案评估与拍板 | 需求或计划文档 | 按风险/价值/工作量排序；给出可选方案；等用户选择 | 用户确认范围；只评估时不改文件 |
| 3. 版本与范围确认 | 用户要求/`VERSION` | 需要升版本时用 `scripts/set-version.sh` 同步；列出验收点 | `scripts/check-version.sh` 通过 |
| 4. 实现 | 已确认方案 | Rust 核心实现 → 绑定/契约同步 → Flutter UI → 测试 → 文档 | 最小改动、职责边界正确、兼容性保持 |
| 5. 验证 | 工作区改动 | 跑完整 Rust/Flutter 门禁与专项检查 | 全部通过；记录结果 |
| 6. 提交 | 验证通过的改动 | 按特性拆分 commit；`git status` 干净；不打 tag/push | 用户确认提交时执行；提交历史可回滚 |
| 7. 打包 | 用户要求打包 | 构建 release bundle → 生成要求的产物 → 核对时间/大小/格式 | 产物路径与版本正确；未请求的包不伪造 |
| 8. 汇报 | 提交/打包/修复完成 | 说明根因、改动、验证、提交哈希、产物路径、遗留问题 | 简洁、准确、不夸大未验证平台 |

## 3. 阶段 1：需求接收与根因分析

开始任何修改前必须：

1. 执行 `git status --short` 和 `git log -5 --oneline`，确认当前分支、最近提交、是否存在用户未提交的文档或其他改动。
2. 阅读 `README.md`、`docs/development.md`、`docs/architecture.md` 及相关架构专题与 crate/widget 源码；涉及计划项时阅读 `docs/roadmap.md`；查看已完成能力阅读 `docs/features.md`。
3. 用户报告缺陷时，优先定位真实原因，不直接猜补丁。至少确认：
   - 现象在哪个层产生（Rust 状态、DTO/API、Flutter 渲染、平台差异）；
   - 是否有配置/数据前置条件（如自动换行、权限、旧数据库 schema、连接字段）；
   - 是否有可复现输入或可写单元/widget 测试。
4. 若无法在当前环境验证（真实 Windows/IME/真实 SSH 服务器/移动设备等），在汇报中明确说明，不能声称已验证。
5. 用户只要求评估或审查时，不写代码、不改文档结论；输出事实、风险与方案选项。

## 4. 阶段 2：方案评估与用户拍板

用户要求“先评估/给选择方案”时：

1. 只做分析，不修改代码；必要时检查当前实现与计划文档差异（计划中的旧描述可能已部分实现）。
2. 按维度给结论：
   - 风险：低 / 中 / 高（主要看是否触及并发、锁、传输、安全、数据迁移、跨平台）；
   - 价值：是否直接解决用户痛点、是否影响核心路径；
   - 工作量与依赖；
   - 可拆分的子步骤。
3. 推荐“风险最小、收益最高”的组合，并给出备选方案（例如：稳妥质量包 / Web 优化包 / 连接安全包 / 传输增强包 / SSH 高级包）。
4. 等用户拍板或指定组合后再进入实现；不要在评估轮偷改代码。

## 5. 阶段 3：实现规范

### 5.1 架构边界

- Rust crates 负责核心状态：`rsterm-terminal`、`rsterm-connection`、`rsterm-fs`、`rsterm-data`、`rsterm-remote`、`rsterm-highlight`、`rsterm-session-core`、`rsterm-server`、`rust_lib_rsterm`。
- Flutter 只通过 `BridgeContract` / `EditorIpc` 访问 Rust；不能在 UI 层另写一套业务逻辑或重算 SSD 业务状态。
- 大计算/阻塞操作必须放到后台线程或 Rust 工作线程池，并支持取消/合并/有界队列；UI 线程只做增量显示。

### 5.2 API / DTO / 生成绑定

只要改动 `flutter/rust/src/api/**`：

1. 同步更新 DTO（`flutter/rust/src/api/types.rs`）与 `dto.rs` 映射。
2. 运行 FRB 生成（在容器环境中）：
   ```bash
   cd flutter
   flutter_rust_bridge_codegen generate
   ```
   生成后确认 `lib/src/rust/frb_generated.dart` 中 `stem: 'rust_lib_rsterm'`、`ioDirectory` 不为 `UNKNOWN`：FRB 通过 `cargo metadata` 推导库名，离线缓存缺少平台 crate 等信息时会静默回退 `UNKNOWN`，导致桌面/Android 启动时找不到动态库（1.3.2/1.3.3 回归）；`flutter test` 的 `frb_loader_config_test.dart` 会校验该生成结果。
3. 运行 Web codec 生成/检查：
   ```bash
   python3 scripts/generate_web_codec.py
   python3 scripts/generate_web_codec.py --check
   ```
4. 同步共享 Bridge 契约：
   - `flutter/lib/src/app/bridge_contract.dart`
   - `flutter/lib/src/app/bridge_io.dart`
   - `flutter/lib/src/app/bridge_web.dart`
   - `flutter/lib/src/app/editor_ipc_client.dart`
   - `flutter/lib/src/app/editor_ipc_server.dart`
   - `flutter/lib/src/app/editor_ipc_codec.dart`（涉及独立编辑器 IPC 时）
   - `crates/rsterm-server/src/rpc.rs`（涉及 Web RPC 时）
5. 更新 `flutter/test/web_bridge_contract_test.dart` 相关契约检查所需内容（通常无需改测试，但必须跑过）与 codec/编解码测试。
6. 生成文件不手改（`flutter/lib/src/rust/**`、`frb_generated.*`、`web_json_codec.dart` 由工具生成）。

### 5.3 数据库与持久化

- 修改持久化结构必须在 `crates/rsterm-data/src/persist/db/schema.rs` 增加递增 schema 迁移，兼容旧数据库并增加迁移测试。
- 旧字段/旧偏好文件必须能解码：`#[serde(default)]` 或默认值函数；不能要求用户清空配置。
- 凭据敏感字段不下发到 UI DTO；`Debug` 不得输出明文；内存密钥材料按需 `zeroize`。

### 5.4 界面与文案

- 中英文 locale 必须同步修改：`flutter/assets/locales/en.yml`、`flutter/assets/locales/zh-CN.yml`。
- 文案 key 使用语义命名，不写死用户可见文本；新设置项需有标题/说明/默认值。
- 对话框字段校验、错误状态、禁用/加载状态与键盘行为保持可用；主题使用 `AppColors`/`ColorScheme`，不写裸颜色。
- 涉及新 UI 流程时补 widget/单元测试或至少用现有测试框架验证序列化/状态逻辑。

### 5.5 测试与文档

- 每个 bug 修复应补能复现该 bug 的回归测试（Rust 单测、Flutter widget/单测或 codec 测试）。
- 涉及持久化/并发/锁/HTTP 协议/文件操作等高风险路径时，按 [testing.md](testing.md) 补集成测试，更新用例矩阵，并遵守临时目录、临时端口、无真实外网/SSH/`~/.ssh` 的隔离要求。
- 更新 `CHANGELOG.md`：条目写在 `VERSION` 对应版本下；不要把新版本内容写进旧版本章节。
- 架构/流程变化更新对应 `docs/architecture/*.md`、`docs/use-cases.md`，重大决策新增 `docs/adr/NNNN-*.md` 并更新 ADR 索引。
- 文档变更不夹带代码变更之外的新需求；不在规范文档中写死个人绝对路径。

## 6. 阶段 4：验证门禁

### 6.1 常规检查（提交前必须通过）

```bash
cargo fmt --all
cargo fmt --all -- --check
cargo check --workspace --all-targets
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps
```

Flutter 改动（在项目约定的容器环境中执行，或本机已配置 Flutter 3.50.3 环境）：

```bash
cd flutter
flutter --no-version-check analyze
flutter --no-version-check test
```

涉及 Web/版本/agent 时同时检查：

```bash
python3 scripts/generate_web_codec.py --check
bash scripts/check-version.sh
python3 scripts/check-docs.py
bash -n crates/rsterm-remote/src/agent.sh
```

### 6.2 跨环境提示

- Flutter 通常使用项目的 `flutter-rust-env:ubuntu24.04-3.50.3` 容器，并挂载 `caches/pub` 与 Cargo registry/git 缓存；`--no-version-check` 避免新容器执行阻塞的版本/标签拉取。
- 主机缺少 `dpkg-deb` 时，在容器内执行 `./packaging/linux/build-deb.sh amd64 x64`。
- `rpmbuild` 不可用时不要伪造 RPM；在交付说明中明确未生成及原因。
- 涉及真实 Windows IME、真实移动设备、真实 SSH 主机/跳板机时，若本地无法验证，必须在汇报中注明“待在对应环境验证”。

### 6.3 验证判定

- 不能只看部分测试；涉及共享 API/核心状态时跑完整 workspace。
- 新增测试若偶发（flaky）必须修复或移除原因，不留下确定性依赖（避免依赖真实网络、真实 `~/.ssh`、固定端口）；集成测试夹具、用例编号与稳定性约定见 [testing.md](testing.md)。
- 修改生成绑定后必须重新跑 Web codec 一致性检查与 Flutter 全量测试。

## 7. 阶段 5：提交规范

### 7.1 何时提交

- 用户明确要求“提交 / commit / 分特性提交”时才提交。
- 用户要求先审阅文档、先慢慢测试或明确“不提交”时：保持未提交工作区，不自行提交、 amend、rebase 或打包。
- 用户要求“分特性提交”时：按逻辑特性拆分，不把一个功能的所有零散杂项混成一个无意义 commit，也不要把多个独立需求糊在一起。
- 用户指出前一个 commit 内容错位并要求“rebase 过去”时：修改后使用本地 `git commit --amend`/交互式 rebase 将修正并入对应提交；不改写已推送历史（本仓库默认用户自行推送/tag）。

### 7.2 拆分方法

- 先做基础模型/生成绑定变更（如 DTO、schema、FRB、web codec），再分别提交各自运行时/UI/测试特性；或按依赖顺序保证每个 commit 语义清晰。
- 同一特性的代码、对应测试、必要的生成文件应放在同一提交；大范围生成的共享文件可在共享基础提交中统一落地。
- 文档/i18n 可单独一个 `docs:` commit，或随对应功能提交；若用户要求分开，按用户要求。
- 使用 `git add <具体文件>` 精确暂存；工作区存在用户未提交文档时，禁止不加判断地 `git add -A` 把用户文档卷入提交。
- 部分暂存同一文件时可使用 `git apply --cached` 或 `git add -p`，提交前用 `git diff --cached --stat` 检查。
- 提交后检查 `git status --short` 与 `git log --oneline -N`，确保工作区干净（除非用户要求保留未提交改动）。

### 7.3 Commit 信息

- 遵循 [Conventional Commits](https://www.conventionalcommits.org/)：`type(scope): subject`，type 见 `development.md`。
- 主题使用中文/英文均可但同仓库保持一致；本仓库近期采用中文 subject，scope 使用英文模块名（如 `editor`、`ssh`、`transfer`、`web`、`settings`、`terminal`、`docs`、`api`）。
- 不在 subject 末尾加句号；一个 commit 只表达一个意图；必要时在 body 说明原因/兼容影响/验证。
- 示例：
  - `chore(api): 扩展 1.2.8 连接偏好与高亮数据模型`
  - `fix(editor): 合并高亮任务并提示截断`
  - `feat(transfer): SFTP 断点续传与并行队列`
  - `perf(web): 启用 keep-alive 长轮询并修正 HEAD`
  - `docs: 更新 1.2.8 变更说明、文案与迭代计划`

### 7.4 版本号与发布

- 版本唯一来源为根 `VERSION`；升级用 `./scripts/set-version.sh X.Y.Z`，同步 `Cargo.toml`、`flutter/pubspec.yaml`、`flutter/rust_builder/pubspec.yaml`；用 `./scripts/check-version.sh` 校验。
- 版本号变更通常单独 `chore` commit，避免与大功能混在一起（用户另有要求时按用户要求）。
- 不自行 push、不自行打 tag；Release 流程由 Owner 按 `development.md` 和 `.github/workflows` 执行。
- `CHANGELOG.md` 条目必须位于当前 `VERSION` 对应章节；改错章节时用 amend/rebase 并入文档提交，并检查 `git status`。

## 8. 阶段 6：打包规范

打包必须在用户明确要求时执行；用户指定“仅打包 AppImage”时只生成该产物，用户说“并打包/打包”时按本仓库标准本地产物集打包（若当前环境缺少工具，明确说明缺项）。

### 8.1 Linux 桌面产物

1. 构建 Flutter Linux release bundle：
   ```bash
   FLUTTER_RUST_IMAGE=flutter-rust-env:ubuntu24.04-3.50.3 ./packaging/dev/build-flutter.sh linux release
   ```
2. 生成 Linux 包：
   ```bash
   ./packaging/linux/build-tarball.sh x64
   ./packaging/linux/build-appimage.sh x64
   ./packaging/linux/build-arch.sh x64 x86_64
   # 宿主机无 dpkg-deb 时在容器内执行：
   docker run --rm -v "$PWD":/work -w /work flutter-rust-env:ubuntu24.04-3.50.3 bash -lc "./packaging/linux/build-deb.sh amd64 x64"
   ```
3. 输出：
   - `dist/rsTerminal_<version>_linux-x64.tar.gz`
   - `dist/rsTerminal_<version>_linux-x86_64.AppImage`
   - `dist/rsterm-<version>-1-x86_64.pkg.tar.zst`
   - `dist/rsTerminal_<version>-1_amd64.deb`
   - 如有 `rpmbuild` 且用户需要：`dist/rsterm-<version>-1.x86_64.rpm`（不可用时不伪造）。

### 8.2 Web 服务端产物

1. 构建 Flutter Web（容器内）：
   ```bash
   docker run --rm -v "$PWD":/work -v "${FLUTTER_RUST_ENV:-$HOME/docker/flutter-rust-env}/caches/pub:/home/dev/.pub-cache" -w /work/flutter flutter-rust-env:ubuntu24.04-3.50.3 bash -lc "export PUB_CACHE=/home/dev/.pub-cache && flutter --no-version-check build web -t lib/main_web.dart --release --no-wasm-dry-run --no-web-resources-cdn"
   ```
   （`caches/pub` 路径可用 `FLUTTER_RUST_ENV` 等价环境替代；文档/脚本中优先用环境变量或约定路径说明。）
2. 生成服务端包：
   ```bash
   ./packaging/web/build-linux-server.sh
   ./packaging/web/build-linux-server-appimage.sh x64
   ```
3. 输出：
   - `dist/rsTerminal-web-<version>-linux-x86_64/`（解包目录）
   - `dist/rsTerminal-web_<version>_linux-x64.tar.gz`
   - `dist/rsTerminal-web-server_<version>_linux-x86_64.AppImage`

### 8.3 打包后检查

- 核对 `VERSION` 与 `scripts/check-version.sh`。
- 核对每个 `dist/` 产物时间戳、大小和文件类型（`ls -lh --time-style=long-iso`、`file`）。
- 代码改动后必须重新构建受影响的产物；**纯文档改动不需要重新打包**。
- 汇报中列出实际生成的产物绝对/相对路径及未生成项（如缺少 `rpmbuild`）。
- 不删除用户已有历史 `dist/` 产物；新版本产物与旧版本共存。

## 9. 阶段 7：汇报格式

完成实现、提交或打包后，汇报至少包含：

1. **结论/根因**：用户报告现象的直接原因（如“内部 TextField 滚动通知误触发外层 Scrollbar”）。
2. **改动**：按特性列出关键行为变化，不贴大段代码。
3. **验证**：执行的命令/测试数量与结果；跨平台无法验证项单独说明。
4. **提交**：分特性列出 commit 哈希与标题（如用户要求提交）。
5. **产物**：打包时列出 `dist/...` 路径及缺失项说明。
6. **状态**：是否已提交、是否已打包、是否推送/tag（默认不推送/不 tag）。
7. **风险/后续**：真实环境待验证、依赖工具缺失、已知限制。

## 10. 常见场景决策表

| 场景 | 行为 |
|------|------|
| 用户只要求评估/给方案 | 只读分析；不改代码、不提交；给出风险/价值/方案 |
| 用户要求“先别提交，我慢慢测试” | 保留未提交改动；不提交；不打包（除非用户同时要求） |
| 用户要求“提交” | 先跑门禁；按特性拆分 commit；再汇报哈希；不 push/tag |
| 用户要求“分特性提交并打包” | 按特性提交后构建并生成标准产物；核对版本与产物 |
| 用户指出 changelog 写错章节 | 修正到 `VERSION` 对应章节；若文档已在最新 commit，用 amend/rebase 并入 |
| 用户要求“把文档写进去” | 更新相关 docs/architecture/use-cases/security-model/protocols/ADR/features/roadmap + CHANGELOG；按用户要求决定是否暂不提交 |
| 用户要求“审阅后再提交” | 文档改动留工作区未提交；等用户确认后再提交 |
| 修复后需要用户测试 | 可只重打用户需要的产物（如仅 AppImage）；汇报路径与验证结果 |
| 依赖工具/平台缺失 | 不伪造产物/结果；说明缺少工具或需在 Windows/Android/真实 SSH 环境验证 |
| 工作区有用户未提交文档 | 先读取，不覆盖；提交时精确暂存，不把用户改动误纳入 commit |

## 11. 提交前检查清单

- [ ] 已确认当前 `git status` 与最近提交，未覆盖用户未提交文件。
- [ ] 根因已定位，改动范围符合用户确认方案。
- [ ] 业务逻辑在 Rust；Flutter 只投影状态；未在 UI 层重复实现业务。
- [ ] API/DTO 改动已同步 FRB 生成、Web codec/bridge、独立编辑器 IPC 与 server rpc。
- [ ] 旧数据库/旧配置/旧 DTO 兼容；schema 迁移与测试齐全。
- [ ] 中英文 locale 同步；无硬编码用户文案。
- [ ] 新增/修改行为有回归测试；测试不依赖真实外网/真实 `~/.ssh`。
- [ ] `CHANGELOG.md` 在正确版本章节；架构专题/用例/ADR 文档按需更新；`python3 scripts/check-docs.py` 通过。
- [ ] Rust fmt/check/clippy/test/doc 与 Flutter analyze/test 全部通过。
- [ ] Web codec/版本/agent 检查通过（涉及对应路径时）。
- [ ] 提交按特性拆分，commit message 符合 Conventional Commits；工作区干净。
- [ ] 打包仅在用户要求时执行；产物位于 `dist/` 且命名/版本正确；未生成项已说明。
- [ ] 汇报包含根因、验证、提交、产物与限制；未推送/tag。
