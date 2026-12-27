# ADR-0003: Web 认证边界、HTTP keep-alive 与长轮询

- 状态：Accepted
- 日期：2026-12-27
- 相关代码：`crates/rsterm-server/src/{main.rs,http.rs,rpc.rs,state.rs,static_files.rs}`、`flutter/lib/src/app/{bridge_web.dart,web_json_codec.dart}`

## 背景

Web 客户端最初每个 `tick()` 都新建 TCP 连接发起 `POST /api/rpc`，活跃终端约每 16ms 一次，空闲仍高频轮询；同时需要满足非回环绑定的认证、Host/Origin 校验、请求体/并发限制、静态资源越界与 `HEAD` 正确性等安全/协议要求。

## 决策

1. **认证与请求边界**：
   - 默认仅监听回环；绑定非回环必须提供 `--token`/`RSTERM_WEB_TOKEN`。
   - token 比较使用常量时间实现；支持 `X-Rsterm-Token`、登录换取 `HttpOnly; SameSite=Strict` Cookie；`POST /api/login` 校验后移除地址栏 token。
   - `/api/*` 校验 Host/Origin 防 DNS rebinding；允许 `--allow-host` 扩展；请求体 `/api/*` 4 MiB、其他 64 KiB；默认并发连接 128，支持 `--max-connections`。
   - 静态路径拒绝 `..`/NUL/反斜杠并 `canonicalize` 前缀校验；`HEAD` 返回正确 `Content-Length` 但不写 body。
2. **HTTP/1.1 keep-alive**：
   - 响应按请求 `Connection`/HTTP 版本返回 `keep-alive`/`close`；连接工作循环顺序处理复用请求，并保留流水线剩余字节。
   - 读超时 30 秒（支持空闲复用），写超时 5 秒。
3. **webPoll 长轮询**：
   - 浏览器 `Bridge.tick()` 发送 `waitMs: 25000`；服务端无变更时等待，数据变化或 25 秒超时返回。
   - 服务端缓存维护 `generation`，实际投影变化时递增并通过 `Condvar` 唤醒；客户端游标独立维护会话版本、帧/列表/监控版本、事件序号与主机密钥提示集合。
   - 保留原有增量 delta 字段/语义，移除浏览器对“每秒新建连接”的依赖。

## 后果

### 正面

- 空闲时几乎不产生轮询请求；活跃时通过长轮询在数据变化后立即返回。
- 浏览器连接可复用，减少 TCP/线程开销与 `Connection: close` 频繁重连。
- 协议层边界（HEAD、流水线、超时）有测试覆盖。

### 代价/风险

- 每连接保留一个服务端线程等待长轮询/keepalive，仍受 `max-connections` 限制；后续可评估异步/事件循环模型。
- 服务端后台 tick 线程仍按会话活跃度轮询 Engine；CPU 优化空间见迭代计划 R2-2。
- Cookie 目前无服务端会话状态；token 校验为无状态模式。

### 缓解

- 长轮询等待使用条件变量而非忙轮询；客户端/服务端超时明确（25s/30s）。
- 保留原 delta 契约和 `web_bridge_contract_test.dart` / codec 测试。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| SSE / WebSocket | 当前冻结需求优先最小改造；需要新协议、代理/部署与测试成本，列为后续评估 |
| 仅 keep-alive 不做长轮询 | 仍每秒大量空请求，无法解决空闲轮询放大 |
| 浏览器直接连接数据库/本地端口 | 不符合 Web 安全模型且跨机器不可行 |

## 验证

- `http::tests::keep_alive_connection_serves_sequential_requests`
- `http::tests::buffered_reader_preserves_pipelined_request`
- `http::tests::head_response_keeps_content_length_without_body`
- `tests::static_head_omits_body_but_keeps_headers`
- `state::tests::long_poll_waiter_wakes_on_generation_change_and_times_out`
- Flutter `web_bridge_contract_test.dart`、`web_json_codec_test.dart`。
