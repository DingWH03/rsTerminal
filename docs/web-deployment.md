# rsTerminal Web 服务部署与安全指南

本文补充 `rsterm-server` 在反向代理 HTTPS、systemd 与容器中的部署方式。程序默认只建议绑定回环地址；**不要把明文 HTTP 直接暴露到公网或不可信网络**。完整参数以 `rsterm-server --help` 为准。

## 1. 部署边界

- 推荐拓扑：`浏览器 → HTTPS 反向代理（TLS 终止）→ 127.0.0.1:7337 rsterm-server`。
- 非回环绑定必须配置 `--token` 或 `RSTERM_WEB_TOKEN`，否则服务拒绝启动；token 只是认证凭据，**不能替代 TLS**。
- `--token` 只接受常量时间比较；建议使用高熵随机值，例如 `openssl rand -hex 32`，并放在权限受限的环境文件或 Secret 管理中，不要提交到仓库。
- 登录后浏览器携带 `HttpOnly; SameSite=Strict` Cookie，后续 `/api/*` 只接受 `X-Rsterm-Token` 或 Cookie；查询参数 token 仅保留给初始登录兼容。
- 在 HTTPS 反向代理后启用 `--secure-cookie` 或 `RSTERM_WEB_SECURE_COOKIE=1`，让登录 Cookie 带 `Secure`；纯本机 HTTP 调试保持默认关闭即可。
- Host/Origin 校验默认只允许回环/实际绑定主机；通过自定义域名访问时，用重复 `--allow-host NAME` 或 `RSTERM_WEB_ALLOWED_HOSTS=a,b` 显式加入。
- `--max-connections`（默认 128）、`--max-long-polls`（默认 32，超限返回 503）、`--max-poll-wait-ms`（默认 30000，最大 300000）用于控制连接与长轮询资源；反向代理的读超时应大于长轮询等待时间。

服务已内置：

- `/healthz` 健康探针（健康检查/容器 liveness-ready 用途）。
- 响应安全头：`X-Content-Type-Options`、`Referrer-Policy`、`X-Frame-Options`、`Permissions-Policy`，HTML 响应带 CSP。
- 静态资源 ETag/304、单段 `Range`（206/416/HEAD）、`Accept-Ranges: bytes`，文件内容流式发送而不整文件读入内存。
- HTTP/1.1 keep-alive、JSON-RPC `webPoll` 长轮询按数据域唤醒；请求体与读取截止时间有上限。

## 2. 反向代理示例

### Caddy（自动 HTTPS）

```caddyfile
terminal.example.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:7337
}
```

### Nginx（已有证书）

```nginx
server {
    listen 443 ssl http2;
    server_name terminal.example.com;

    ssl_certificate     /etc/letsencrypt/live/terminal.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/terminal.example.com/privkey.pem;

    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;

    location / {
        proxy_pass http://127.0.0.1:7337;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        # 长轮询默认最多等待 30 秒，代理读超时应略大于该值
        proxy_read_timeout 60s;
        proxy_buffering off;
    }
}
```

说明：

- `proxy_set_header Host $host;` 会设置请求 `Host`；若服务端使用 `--allow-host`，需允许该公网域名。也可以让代理转发 `Host: 127.0.0.1:7337` 并在服务端继续只允许回环主机，但同源校验仍应保证只有你的域名入口。
- 服务端不会自动读取 `X-Forwarded-Proto`；HTTPS 部署需显式设置 `--secure-cookie` 或 `RSTERM_WEB_SECURE_COOKIE=1`，并建议在代理层增加 HSTS。
- 流式静态响应与 Range 请求可由代理原样转发；不要让代理缓存认证后的 `/api/*` 响应。
- 轮换 token 时替换环境文件并重启服务，旧 Cookie 将随 token 更换失效；当前版本没有独立注销/热轮换接口。

## 3. systemd 示例

`/etc/rsterm/web.env`（权限 `0600`）：

```ini
RSTERM_WEB_TOKEN=replace-with-high-entropy-token
RSTERM_WEB_BIND=127.0.0.1:7337
RSTERM_WEB_SECURE_COOKIE=1
RSTERM_WEB_MAX_LONG_POLLS=32
RSTERM_WEB_MAX_POLL_WAIT_MS=30000
RSTERM_WEB_ALLOWED_HOSTS=terminal.example.com
```

`/etc/systemd/system/rsterm-web.service`：

```ini
[Unit]
Description=rsTerminal Web Server
After=network.target

[Service]
Type=simple
User=rsterm
Group=rsterm
EnvironmentFile=/etc/rsterm/web.env
Environment=XDG_CONFIG_HOME=/var/lib/rsterm/config
ExecStart=/opt/rsterm/rsterm-server --web-dir /opt/rsterm/web
Restart=on-failure
RestartSec=2
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/var/lib/rsterm

[Install]
WantedBy=multi-user.target
```

`rsterm-server` 的配置目录由运行用户的环境决定，默认使用独立的 `rsterminal-server` 子目录（与桌面版 `rsterminal` 分离）；上例通过 `XDG_CONFIG_HOME=/var/lib/rsterm/config` 将实际目录变为 `/var/lib/rsterm/config/rsterminal-server`，把持久化配置/数据库放在允许写入且受保护的运行目录，不要给服务用户整个宿主可写权限。

## 4. 容器示例

镜像内只需暴露服务端口并持久化配置目录；不要让容器直接监听明文公网端口，仍建议由宿主机反向代理终止 TLS：

```bash
# /etc/rsterm/web.env 权限 0600，包含 RSTERM_WEB_TOKEN / RSTERM_WEB_BIND 等变量
docker run -d --name rsterm-web \
  --network host \
  --env-file /etc/rsterm/web.env \
  -e RSTERM_WEB_BIND=127.0.0.1:7337 \
  -e RSTERM_WEB_SECURE_COOKIE=1 \
  -e XDG_CONFIG_HOME=/var/lib/rsterm/config \
  -v rsterm-data:/var/lib/rsterm \
  rsterm-web:1.3.4
```

> 注：当前版本直接支持 `--token` / `RSTERM_WEB_TOKEN`，请通过权限受限的 `--env-file`、容器 Secret 环境变量或受控启动包装脚本注入，不要把 token 写入镜像、仓库或共享命令历史。

容器健康检查：

```bash
curl -fsS http://127.0.0.1:7337/healthz
```

## 5. 多实例与持久化注意

- 同一配置目录的 `app.db` 通过 OS 文件锁限制单写者：只有第一个进程可写，第二个进程会进入只读（写入返回明确错误）；多个 Web 实例不要共享同一个配置目录作为可写后端。
- 静态资源来自 `--web-dir`；更新 Flutter Web 产物后重启服务或确保部署目录原子替换，客户端可通过 ETag/304 重新验证。
- 日志目录由运行用户配置（默认 `<配置目录>/logs`，可用 `RSTERM_LOG_DIR` 覆盖），注意限制权限并避免把 token/密码写入日志；使用 `RSTERM_DB_PASSWORD` 时请通过受保护的环境/Secret 注入。Web 界面的诊断复制/导出会通过已认证 RPC 请求服务端日志的尾部脱敏摘录（默认最多 160 行/16 KiB，遵循服务端 `RSTERM_LOG_DIR` 或配置目录下 `logs/`）；若日志不可读或为空则报告中会注明无摘录，排障时仍可到服务器主机查看日志目录。分享前请检查脱敏后的内容仍可能包含本机路径、用户名或主机名。
- 多标签共享同一 Engine 会话；需要隔离用户时请为每个用户部署独立进程/配置目录，而不是依赖单个共享实例。
