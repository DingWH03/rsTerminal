# ADR-0008: 数据库迁移、配置兼容与凭据边界

- 状态：Accepted
- 日期：2026-12-27
- 相关代码：`crates/rsterm-data/src/persist/**`、`crates/rsterm-data/src/prefs/**`、`flutter/rust/src/api/{types.rs,engine/dto.rs}`

## 背景

rsTerminal 将连接、用户、SSH 密钥、终端配置、命令与偏好持久化到 SQLite/JSON；早期版本存在明文密码下发 UI、schema 迭代与旧 `prefs.json`/`settings.json` 兼容问题。后续新增 ProxyJump/端口转发、更新检查开关等字段时，必须让旧数据库/偏好文件无损升级。

## 决策

1. **版本化 schema 迁移**：
   - `schema.rs` 维护递增 `SCHEMA_VERSION`（当前 8），每次 `migrate` 按 `user_version` 逐级执行迁移；破坏性结构重建（v4）、增量 `ALTER TABLE`（v7 添加 `proxy_jump`、`port_forwards`）与默认值迁移（v8 将旧默认 Profile 的键盘模式切为功能键、非默认 Profile 保留）均提供测试。
   - 旧数据库中的遗留连接/配置/密钥可读；默认值填充（如 `port_forwards='[]'`、env_vars 默认值）。
2. **配置文件兼容**：
   - `prefs.json` 使用 `serde(default)`/默认值函数；读取旧格式失败时尝试 legacy `settings.json` 迁移，再回退默认值。
   - 新偏好字段（如 `monitor_remote_files`、`editor_word_wrap`、`check_updates`、`update_check_prompted`）旧文件缺失时采用明确默认值；`check_updates` 与 `update_check_prompted` 默认 `false`，首次启动由 UI 询问是否启用启动更新检查（旧配置若已保存 `check_updates=true` 则保留该选择，不重复询问）。
3. **凭据 DTO 收敛**：
   - `ConnectionData`/`UserData` 密码字段仅在客户端显式提交时作为输入；`bootstrap`/列表 DTO 始终返回 `None` 并通过 `has_ssh_password`/`has_password` 标记已有凭据。
   - 设置/修改密码走独立 API；敏感类型 `Debug` 输出脱敏，内存密钥/口令/数据库数据密钥使用 `zeroize` 清理。
4. **数据库写入一致性**：
   - 变更通过 `Persist::batch` savepoint 合并写入并单次落盘；原子写盘使用临时文件 + rename + fsync。
   - 数据库加密使用 Argon2id 派生 KEK 包装 AES-256-GCM 数据密钥；`db.key` 与数据库同目录的自动解锁是已知威胁模型折中，后续可增加系统 keyring/关闭自动解锁选项。

## 后果

### 正面

- 旧版本数据可平滑升级；新增字段不会导致启动失败。
- 明文密码不随 bootstrap/日志/调试输出泄露到 UI 或日志。
- schema 迁移与批处理有回归测试，升级风险可控。

### 代价/风险

- 每次改动持久化结构都需要写迁移和测试，并更新 Types/DTO/FRB/Web codec。
- 未启用数据库加密时凭据仍保存在 `app.db`（系统 keyring 尚未实现）；`db.key` 自动解锁密钥与 DB 同目录。
- `check_updates`/`update_check_prompted` 等默认值与老版本行为需通过默认值/测试保持兼容。

### 缓解

- 在 `docs/architecture.md` 与配置/安全文档中明确威胁模型；迭代计划 R2-3 跟踪 keyring/关闭自动解锁。
- 迁移测试覆盖 v1/v3 → 最新版本以及旧偏好反序列化。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 每次 schema 变化重建整库 | 会丢用户数据/凭据，不可接受 |
| 凭据直接存在明文 JSON | 权限与泄露风险更高 |
| 忽略旧配置兼容直接报错 | 升级体验差且违背兼容承诺 |

## 验证

- `persist::db::schema::tests`（v1/v3 迁移、最新 schema 列、connection roundtrip）
- `persist::tests`（batch flush/rollback、加密往返、密码不回显、poisoned lock）
- `prefs::tests`（默认值与 roundtrip）
- `types::tests::sensitive_dtos_redact_debug_output` / `dto::tests::mapped_dtos_omit_plaintext_passwords`
- `scripts/check-version.sh` 与 Web codec 检查。
