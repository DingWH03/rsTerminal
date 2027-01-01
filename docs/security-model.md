# rsTerminal 安全模型与信任边界

本文描述 rsTerminal 的资产、信任边界与安全约束，补充 [SECURITY.md](../SECURITY.md)（漏洞披露）与 [PRIVACY.md](../PRIVACY.md)（隐私/联网行为）。实现细节与安全边界见 [architecture.md](architecture.md) 及对应专题（尤其是 [connection.md](architecture/connection.md)、[web.md](architecture/web.md)、[runtime.md](architecture/runtime.md)），未完成加固项见 [roadmap.md](roadmap.md)。

## 1. 资产与威胁

需要保护的资产：

- SSH 密码、私钥、口令、代理转发配置与数据库加密密钥。
- 本地/远端文件读写权限、终端会话内容与剪贴板。
- 持久化数据（连接、配置、SSH 密钥、日志/诊断导出）。
- Web 服务端会话、token/Cookie 与可执行操作（终端输入、文件写入、配置修改）。

主要威胁：恶意远端主机/SFTP 服务端、恶意 SSH 主机密钥、跨站请求/浏览器同源绕过、同机恶意进程、特制终端输出或主题/文件内容导致的解析崩溃/资源耗尽、误配置导致公网暴露、更新/发布产物被篡改。

## 2. 信任边界

| 边界 | 防护要点 |
|------|----------|
| SSH 主机身份 | `known_hosts` 校验；未知主机显示 SHA256 指纹并显式确认；密钥变更拒绝；`.ssh` 与 `known_hosts` 权限收紧并持锁原子追加（ADR-0002） |
| 凭据与存储 | UI DTO 不返回明文密码/私钥；敏感类型 Debug 脱敏；SQLite 可选 AES-256-GCM 加密 + Argon2id 包装数据密钥；配置目录 Unix 权限收紧为 0700，加密库/元数据/目录初始化失败时 fail-closed，不覆盖原库；启动成功后清理旧迁移备份，避免已删除凭据残留 |
| 本地文件访问 | 路径规范化与单段名校验，拒绝绝对路径、分隔符、`..`、NUL 与跨平台保留名，远程导入/拖放目标同样校验；打开/拖拽/编辑器临时文件使用用户私有目录与上限；本地目录复制先写暂存目录并原子替换，失败清理暂存 |
| 独立编辑器 IPC | 本机 IPC 仅允许配置目录内私有 endpoint/权限；握手校验 token，关闭前确认未保存文档；不直接共享内存/数据库 |
| Web 服务端 | 非回环绑定强制 token；常量时间比较；登录后 Cookie（`HttpOnly; SameSite=Strict`）或 `X-Rsterm-Token`；Host/Origin 按 scheme+host+port 校验；JSON Content-Type 要求；安全响应头/CSP；连接/长轮询限流、认证失败限速与单连接生命周期/请求上限 |
| 浏览器/Web 客户端 | 登录后 token 通过 header 传递并清理地址栏；外部链接打开不执行服务端系统 handler；OSC 8/远程链接经用户确认并按协议白名单打开 |
| 远端文件/终端输入 | SFTP READDIR/拖拽/下载拒绝路径遍历；终端解析器对 OSC/DCS/CSI/ESC 缓冲区与参数设上限；Web/编辑器输入严格校验整数与尺寸 |
| 凭据生命周期 | 临时文件权限限制与清理；删除凭据配合 `secure_delete`；日志/诊断导出前脱敏密码、token、PEM 私钥等敏感片段 |

## 3. 部署安全默认值

- `rsterm-server` 默认仅绑定 `127.0.0.1:7337`；非回环绑定必须配置 `--token` 或 `RSTERM_WEB_TOKEN`。
- 生产部署必须经 HTTPS 反向代理并启用 `--secure-cookie` / `RSTERM_WEB_SECURE_COOKIE=1`，具体要求见 [web-deployment.md](web-deployment.md)。
- `--token`、`RSTERM_WEB_TOKEN`、`RSTERM_DB_PASSWORD`、SSH 密码等只应通过受限环境文件/系统 Secret 注入，不写入仓库或共享命令历史。
- 发布构建要求 Android release 签名配置 fail-closed；发布产物校验动态库/FRB loader/第三方声明与 SHA256SUMS。GPG/Windows 签名未配置时必须在发布记录中如实标注。

## 4. 已知边界与后续项

- 系统 keyring 尚未接入，加密数据库自动解锁依赖同目录 `db.key`，关闭自动解锁选项与密钥迁移仍待实现（`R2-3`）。
- 主机密钥确认取消/按连接隔离/并发去重仍有剩余项（`R3-6`）；跨平台原子替换、失败恢复与更完整路径校验继续在 `R3-1`/`R4-1`/`R4-3` 跟踪。
- Web 每连接 OS 线程模型、审计/注销轮换与协议版本/能力协商仍未完成（`R3-5`/`R4-7`/`R4-8`）；认证失败限速、连接生命周期与请求上限已补齐。
- 详细活跃问题、状态与验收标准见 [roadmap.md](roadmap.md)。
