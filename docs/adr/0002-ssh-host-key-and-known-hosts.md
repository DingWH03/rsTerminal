# ADR-0002: SSH 主机密钥校验与 known_hosts 加固

- 状态：Accepted
- 日期：2026-12-27
- 相关代码：`crates/rsterm-connection/src/host_keys.rs`、`crates/rsterm-connection/src/ssh.rs`、`crates/rsterm-fs/src/sftp.rs`、`flutter/rust/src/api/engine.rs`

## 背景

早期 `check_server_key` 直接返回 `Ok(true)`，等价于关闭 SSH 主机密钥校验，存在中间人攻击（MITM）风险。同时，首次使用（TOFU）需要与用户交互确认指纹；记录新密钥时若直接追加 `known_hosts`，可能产生权限过宽、并发写入交错或文件半行。

## 决策

1. **默认拒绝未知主机，允许显式确认后信任**：
   - 使用 `~/.ssh/known_hosts`（支持 `RSTERM_KNOWN_HOSTS` 覆盖；Android 使用应用数据目录 `.ssh/known_hosts`）。
   - 未知主机发送 `HostKeyProbe`（host/port/key_type/SHA256 fingerprint）给 UI；用户接受后才记录并连接，拒绝或超时则失败。
   - 已有主机密钥变更始终保持拒绝并返回明确风险信息，不提供“忽略变更”捷径。
   - 终端 SSH 与 SFTP 连接均经过同一校验逻辑。
2. **安全的 known_hosts 写入**：
   - 创建/校正 `.ssh` 为 `0700`、`known_hosts` 为 `0600`（Unix）。
   - 打开文件持有独占文件锁，锁内重新检查，按需追加并 `sync_all`，减少并发首次信任的重复/交错写入。
   - 校验比较前规范化 `PublicKey`（忽略 comment），避免仅注释不同导致误判。
3. **测试不访问真实 `~/.ssh`**：使用临时目录、生成的测试密钥、并发线程写入测试。

## 后果

### 正面

- 首次连接行为透明：用户能看到并确认确切指纹。
- 主机密钥变更不会静默通过，阻止常见 MITM 场景。
- `.ssh`/`known_hosts` 权限与并发写安全得到约束和回归测试。

### 代价/风险

- 交互式连接需要等待用户确认（最长超时时间），后续需完善取消/超时清理（R2-5）。
- 进程级 prompt handler 可测试性有限。
- 非默认路径（`RSTERM_KNOWN_HOSTS`）的父目录不会强制设为 0700（仅 `.ssh` 目录）。

### 缓解

- 将“等待中关闭会话/超时清理”列入迭代计划 R2-5。
- 在 UI 中提供明确风险文案与指纹选择操作，默认拒绝。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 首次连接自动接受（盲 TOFU） | 无法防止第一次即被中间人劫持 |
| 提供一键忽略 key changed | 直接破坏 host key 防护 |
| 依赖系统 ssh 二进制/agent 处理 host key | 需要外部进程与终端交互，无法在 UI 内统一控制 |

## 验证

- `host_keys::tests::verifies_known_unknown_changed_keys`
- `host_keys::tests::concurrent_records_are_serialized_without_interleaving`
- `ssh_auth_fallback` / `ssh_agent_auth` 等连接测试。
