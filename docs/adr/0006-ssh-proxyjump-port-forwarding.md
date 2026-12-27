# ADR-0006: SSH ProxyJump 与端口转发

- 状态：Accepted
- 日期：2026-12-27
- 相关代码：`crates/rsterm-connection/src/{params.rs,ssh.rs,forward.rs}`、`crates/rsterm-session-core/src/connect_params.rs`、`crates/rsterm-fs/src/sftp.rs`、`crates/rsterm-data/src/persist/{types.rs,db/schema.rs,db/connections.rs}`、`flutter/lib/src/features/connections/connection_editor.dart`

## 背景

SSH 连接需要支持通过跳板机访问内网主机，并支持本地/远程/动态端口转发。原实现仅在导入 `~/.ssh/config` 时记录/忽略 ProxyJump 提示，没有实际执行跳转或转发；连接配置模型也没有相应字段。

## 决策

1. **连接模型扩展（schema v7）**：
   - `SavedConnection`/`ConnectionData` 新增 `proxy_jump: Option<String>` 与 `port_forwards: Vec<SavedPortForward>`（local/remote/dynamic + bind/target host/port）。
   - 数据库迁移 v7 为 connections 添加 `proxy_jump` 与 `port_forwards`（JSON）列；旧数据默认空。
   - 连接编辑器新增 ProxyJump 文本框与端口转发增删 UI；`~/.ssh/config` 导入保留 `proxy_jump`。
2. **ProxyJump 实际连接**：
   - `proxy_jump` 支持逗号分隔多级跳板，元素可为已保存 SSH 连接名/id（使用该连接的 host/port/auth）或内联 `[user@]host[:port]`（内联复用目标连接凭据，显式 user 覆盖用户名）。
   - SSH 会话与 SFTP 连接均通过跳板链：逐跳建立 SSH、认证、以 `channel_open_direct_tcpip` 打开到下一跳/目标的流，目标连接复用该流；终端共享 SFTP 与独立 SFTP 客户端均支持。
   - 跳板 handle 保持在会话生命周期内；断开时一并释放。
3. **端口转发**：
   - `-L` 本地监听：接受本地 TCP 连接，经 `channel_open_direct_tcpip` 转发到目标（目标由 SSH 服务器侧解析）。
   - `-R` 远程监听：调用服务器 `tcpip_forward` 注册反向路由；客户端 Handler 接收 `server_channel_open_forwarded_tcpip` 并按端口映射转发到本地目标；会话结束断开。
   - `-D` 动态 SOCKS5：本地监听，实现无认证 SOCKS5 CONNECT（IPv4/域名/IPv6），经 SSH direct-tcpip 转发。
   - 绑定地址为空默认 `127.0.0.1`；本地/远程/动态监听任务在会话期间运行，失败记录日志不伪造成功；需要服务器允许转发。
4. **参数通过窄类型传递**：`SshConnectParams` 增加 `jump_hosts: Vec<JumpHostSpec>` 与 `forwards: Vec<PortForwardSpec>`，由 Engine `connect_params` 从保存连接和用户/密钥解析。

## 后果

### 正面

- 终端与文件管理器的 SSH/SFTP 均可经多级跳板访问；`~/.ssh/config` 导入后不再只是一个提示。
- 连接级端口转发随会话自动建立，无需外部命令行工具。
- 转发/跳板配置持久化并随备份/导出保存在连接记录中。

### 代价/风险

- SSH 会话结构更复杂：需要持有跳板 handles、转发任务与反向路由表。
- 内联跳板复用目标凭据，若跳板账号密码/密钥不同需先保存为独立连接；远程转发还依赖服务端 `AllowTcpForwarding`/`GatewayPorts` 配置及账号权限。
- SOCKS5 当前仅支持无认证 CONNECT；不支持 BIND/UDP ASSOCIATE。
- 转发失败目前记录日志为主，尚无专门的活动转发状态面板。

### 缓解

- 连接编辑器提示跳板格式；解析函数跳过无效端口/目标，启动失败只影响对应转发。
- 会话清理阶段 abort 本地监听任务、断开目标与跳板连接。
- 解析/持久化/转发默认值均有单元测试。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 调用系统 `ssh` 命令行做 ProxyJump/转发 | 依赖外部进程与系统配置，无法在应用内统一认证/指纹/UI 管理 |
| 先只支持单级跳板 | 需求明确多级跳板；实现按列表循环成本可控 |
| 端口转发仅支持 `-L` | 需求包含 `-R/-D`，SOCKS5 与远程转发均可复用 direct-tcpip/Handler 机制 |

## 验证

- `connect_params::tests::resolves_proxy_jump_chain_and_forwards`
- `connect_params::tests::rejects_malformed_proxy_jump_endpoint`
- `persist::db::schema::tests::connection_roundtrips_proxy_jump_and_port_forwards`
- `forward::tests::defaults_empty_bind_host_to_loopback`
- 真实跳板机/服务端转发需在具备 SSH 服务环境手工验证。
