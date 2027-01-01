# Web 服务端与浏览器端架构

本文描述 `rsterm-server` 的无头 Web 服务与 `BridgeWeb` 契约。安全边界详见 [../security-model.md](../security-model.md)，协议索引见 [../protocols.md](../protocols.md)，部署见 [../web-deployment.md](../web-deployment.md)。

## 1. 进程与模块

`rsterm-server` 是单进程 HTTP/1.1 服务：

- `main.rs`：解析 CLI/环境变量、校验绑定与认证策略、启动 Engine 与后台 tick 缓存线程；线程通过条件变量等待 `RuntimeWake` 事件唤醒，超时兜底按状态分级（传输活跃约 50 ms、有会话约 200 ms、空闲约 1000 ms）；慢缓存按约 500 ms 节拍刷新；捕获 panic 写日志。
- `state.rs`：维护会话、终端帧、文件帧、监控与其他投影缓存的增量状态；缓存锁中毒恢复；按域 generation 唤醒长轮询；终端帧/慢投影在全局缓存锁外构建和预编码，再短暂加锁安装。
- `rpc.rs`：JSON-RPC 方法映射到同一 Engine；`webPoll` 支持 `waitMs` 长轮询并返回增量 delta、帧、文件/监视投影和事件；`filesTransfer` 提供轻量传输进度投影。
- `http.rs`/`static_files.rs`：HTTP 解析、keep-alive/流水线保留字节、Host/Origin/认证检查、Flutter Web 静态资源与 SPA 回退；静态响应 ETag/304、单段 Range（206/416）、HEAD 保持 Content-Length，文件按 64 KiB 块流式发送。

## 2. 认证与请求边界

- `--bind` 默认 `127.0.0.1:7337`；非回环绑定必须提供 `--token` 或 `RSTERM_WEB_TOKEN`，否则拒绝启动。
- token 常量时间比较；支持 `X-Rsterm-Token` 与本地受控 `?token=`；`POST /api/login` 可换取 `HttpOnly; SameSite=Strict` 的 `rsterm_token` Cookie，HTTPS 部署可启用 `--secure-cookie`/`RSTERM_WEB_SECURE_COOKIE=1` 追加 `Secure`；Web 客户端登录后从地址栏移除 token。
- `/api/*` 校验 Host 与 Origin（`--allow-host` 可扩展，非回环绑定允许 IP 字面量 Host）以防 DNS rebinding；JSON 请求要求 Content-Type。
- 请求头 ≤64 KiB、`/api/*` 请求体 ≤4 MiB、其他路径 ≤64 KiB；读超时 30 秒（空闲超时）、写超时 5 秒；单连接最多 4096 请求且总生命周期 ≤30 分钟；并发连接默认 128（`--max-connections`/`RSTERM_WEB_MAX_CONNECTIONS`）。
- `webPoll` 等待默认最多 30 秒（`--max-poll-wait-ms`/`RSTERM_WEB_MAX_POLL_WAIT_MS`，上限 300 秒），并发等待默认上限 32（`--max-long-polls`/`RSTERM_WEB_MAX_LONG_POLLS`），超限 HTTP 503；登录失败按 60 秒窗口限速（默认 20 次后 429），合法 token 不受影响。
- 静态资源路径拒绝 `..`、NUL、反斜杠并 canonicalize 校验根目录内，阻止符号链接越界。

## 3. 投影缓存与长轮询

- `WebCache` 缓存会话列表/焦点、终端帧、终端侧栏文件、文件管理器帧、监控、传输状态、文本编辑事件与客户端游标；各域独立 generation，`webPoll` 按客户端可见域构造等待键（`editorOnly` 忽略终端帧/文件帧/监视/传输域），避免无关变化惊群。
- 客户端游标记录已见帧/文件/监视 revision、事件序号、主机密钥提示与 focused 状态；超过 300 秒未活动的客户端会被清理。
- 终端帧以紧凑列式 JSON 预编码为 `Arc<RawValue>`（codes/fgs/bgs/flags/graphemes/underlineColors 并行数组），`webPoll` 只克隆共享引用；缓存按编码后字节记账，默认上限 32 MiB，按访问时间 LRU 淘汰并可对未见 revision 按需回载。
- 终端帧/慢投影在锁外取 Engine 快照并预编码：`refresh_terminal_frames_unlocked` 与 `refresh_slow_caches_unlocked` 先短锁读取 revision/id，锁外获取并编码，再短锁安装；慢投影以 `{revision,data/frame}` 预编码为共享 `Arc<RawValue>`，多客户端只复制 Arc；空 open-jobs 跳过重复序列化。
- 帧/文件列表更新以 revision 比较抑制无变化重编码；传输进度不再递增目录帧 revision，Flutter 仅在传输活跃时调用轻量 `filesTransfer`。

## 4. 浏览器端桥接

- `BridgeWeb` 实现与原生 `Bridge` 相同的 `BridgeContract`，`webPoll` 长轮询消费 delta 并按 revision/缓存更新终端帧、侧栏文件、文件管理器帧、监视与事件；`web_json_codec.dart` 由 `scripts/generate_web_codec.py` 从 Rust DTO 生成，CI 校验无漂移。
- Web 终端帧解码使用 TypedData 列数组，绘制路径按列访问器读取，只有兼容性 `cells[index]` 访问才按需构造对象。
- 独立 Web `/editor` 页面通过同一 RPC 使用编辑器页式 API；多标签聚焦、popup 提示与关闭清理见 [../protocols.md](../protocols.md) 与 ADR。
- HTTPS 反向代理、systemd、容器与安全头配置见 [../web-deployment.md](../web-deployment.md)。

## 5. 相关代码与测试

- Rust：`crates/rsterm-server/src/{main.rs,state.rs,rpc.rs,wire.rs,http.rs,static_files.rs}`。
- Flutter：`flutter/lib/src/app/{bridge_web.dart,web_json_codec.dart}`。
- 测试：`crates/rsterm-server` 单元测试、`crates/rsterm-server/tests/web_server/*`、`flutter/test/{web_bridge_contract_test.dart,web_json_codec_test.dart,terminal_frame_wire_test.dart}`；矩阵见 [../testing.md](../testing.md)。
