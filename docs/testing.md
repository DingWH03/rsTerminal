# rsTerminal 测试策略与集成测试指南

本文说明 rsTerminal 的测试分层、集成测试目录约定、用例矩阵、隔离与稳定性规则，以及新增用例的操作清单。日常验证命令与质量门禁见 [development.md](development.md) 和 [iteration-workflow.md](iteration-workflow.md)，系统边界见 [architecture.md](architecture.md)。

## 1. 目标与原则

测试的目标是让高风险行为**可重复、可定位、可在 CI 中稳定运行**：

1. **风险优先**：并发/锁、持久化、认证边界、长轮询、文件写入、协议与凭据相关改动必须补回归测试。
2. **真实边界用真实组件**：Web 集成测试启动真实 `rsterm-server` 二进制，通过 TCP 发送 HTTP/1.1 与 JSON-RPC；Engine 集成测试使用真实 `Persist` + SQLite 临时目录，而不是全量 mock。
3. **完全隔离**：测试不得读写用户真实配置、真实 `~/.ssh`，不得访问真实外网或 SSH 主机，不得占用固定端口。
4. **确定性优先**：使用临时目录、临时端口、屏障/通道、超时与状态轮询；不用固定 `sleep` 作为主同步手段。
5. **文档与用例同步**：新增/调整集成测试时，同步更新本文的用例矩阵与目录说明。

## 2. 测试分层与目录

| 层级 | 位置 | 职责 | 典型命令 |
|------|------|------|----------|
| 单元测试 | 各 crate / 模块内 `#[cfg(test)]` | 纯函数、解析器、状态机、单个并发原语；执行快、覆盖分支 | `cargo test --workspace` |
| Engine 组件/集成测试 | `flutter/rust/src/api/engine/integration_tests/` | 真实 `Engine` + 真实 `Persist`（独立临时 SQLite）、文件操作、并发写、锁中毒恢复、重启后读取 | `cargo test -p rust_lib_rsterm engine::integration_tests` |
| Web 黑盒集成测试 | `crates/rsterm-server/tests/web_server/` | 启动真实 `rsterm-server` 子进程，验证 HTTP/JSON-RPC、认证/Cookie/安全头、进程锁与重启持久化、长轮询唤醒/限流 | `cargo test -p rsterm-server --test web_server` |
| Flutter 契约/Widget 测试 | `flutter/test/` | Bridge 契约、Web codec、关键交互 Widget | 容器内 `flutter --no-version-check test` |
| 平台/人工验收 | 见迭代计划对应条目 | Windows IME、真实 SSH/ProxyJump、TLS/Android 签名等当前环境无法自动化的场景 | 对应环境执行并记录证据 |

集成测试目录结构：

```text
crates/rsterm-server/tests/web_server/
├── main.rs              # 测试目标入口：声明模块
├── support/
│   └── mod.rs           # 子进程、临时环境、HTTP/JSON-RPC 客户端、统一 payload
├── auth.rs              # WEB-AUTH-*：认证、Host 策略、静态资源安全头
├── diagnostics.rs       # WEB-DIAG-*：诊断日志路径/尾部 RPC
├── persistence.rs       # WEB-PERSIST-*：重启持久化、单写者进程锁
└── long_poll.rs         # WEB-POLL-*：按域唤醒、editorOnly、长轮询限流

flutter/rust/src/api/engine/integration_tests/
├── mod.rs               # 隔离 Engine 夹具、临时目录、公共 payload
├── catalog.rs           # ENGINE-CATALOG-*：目录数据持久化与密码保留
├── diagnostics.rs       # ENGINE-DIAG-*：诊断日志路径/尾部/脱敏
├── files.rs             # ENGINE-FILES-*：本地文件操作、清理、预览批处理与增量文本编辑同步
├── lock.rs              # ENGINE-LOCK-*：锁中毒恢复
├── concurrency.rs       # ENGINE-CONCURRENCY-*：并发写不丢更新
└── terminal.rs          # ENGINE-TERMINAL-*：终端帧投影缓存、配色与自动着色开关
```

## 3. 当前集成测试用例矩阵

用例编号格式为 `AREA-SUBJECT-NN`，每个 `#[test]` 的文档注释以对应编号开头，便于从失败报告快速定位到本文矩阵。

### 3.1 Web 黑盒集成测试

| 用例 ID | 测试函数 | 文件 | 验证内容 |
|---------|----------|------|----------|
| `WEB-AUTH-01` | `authenticated_http_contract_and_host_policy` | `auth.rs` | `/healthz` 可用；未认证 `/api/state` 返回 403；`/api/login` 换取 `HttpOnly; SameSite=Strict` Cookie；Cookie/Header 认证成功，查询参数 token 在登录后被拒绝；伪造 Host 被拒绝 |
| `WEB-AUTH-02` | `static_assets_security_headers_etag_and_byte_ranges` | `auth.rs` | 安全响应头（`nosniff`、`DENY`、`no-store`）；HTML 含 CSP；JS MIME；ETag + `If-None-Match` 返回 304 空 body；Range 返回 206/`Content-Range`/`Accept-Ranges`，HEAD 无 body，越界 Range 返回 416 |
| `WEB-AUTH-03` | `secure_cookie_switch_marks_login_cookie_secure` | `auth.rs` | `--secure-cookie` 与 `RSTERM_WEB_SECURE_COOKIE=1` 两种配置都会在登录 Cookie 中增加 `Secure`（同时保留 `HttpOnly`/`SameSite=Strict`）；默认 HTTP 模式不带 `Secure` |
| `WEB-DIAG-01` | `diagnostics_log_path_and_tail_follow_server_env` | `diagnostics.rs` | 服务端 `RSTERM_LOG_DIR` 覆盖下返回解析路径、脱敏且按 maxLines/maxBytes 限制的日志尾部；token 服务拒绝未认证请求；缺失日志返回 null |
| `WEB-PERSIST-01` | `catalog_and_prefs_survive_server_restart` | `persistence.rs` | 确认服务端配置目录位于隔离临时根内；`savePrefs` 与连接新增/更新写入后在进程重启后仍可读 |
| `WEB-PERSIST-02` | `second_server_is_read_only_while_writer_is_active` | `persistence.rs` | 首个进程持有数据库文件锁时，第二个进程可读已持久化数据但写入明确失败（`already in use`）；首个进程仍可写，重启后保留其写入且不含失败写入 |
| `WEB-POLL-01` | `long_poll_wakes_when_files_frame_changes` | `long_poll.rs` | 普通客户端长轮询在文件帧 revision 变化后提前唤醒，并收到对应 `filesFrames` 投影；不会无谓耗尽完整等待时间 |
| `WEB-POLL-02` | `editor_only_long_poll_ignores_files_frame_changes` | `long_poll.rs` | `editorOnly` 客户端遇到仅文件帧变化时不提前唤醒，等待超时返回且不携带文件/监视/终端文件投影 |
| `WEB-POLL-03` | `long_poll_limiter_returns_503_and_releases_slot` | `long_poll.rs` | `--max-long-polls 1` 下并发等待仅一个成功，其余返回 HTTP 503 与明确错误；等待结束后槽位释放、后续请求成功 |

### 3.2 Engine 组件/集成测试

| 用例 ID | 测试函数 | 文件 | 验证内容 |
|---------|----------|------|----------|
| `ENGINE-CATALOG-01` | `catalog_mutations_persist_and_preserve_secrets_across_reopen` | `catalog.rs` | 连接/配置/用户/命令的保存、更新、删除在重开数据库后保持；更新连接/用户未传密码时保留既有凭据；DTO 不返回明文密码；删除命令不残留 |
| `ENGINE-CATALOG-02` | `unnamed_connection_persists_without_a_name` | `catalog.rs` | 保存连接允许空名称，bootstrap 与重开数据库后名称保持为空 |
| `ENGINE-FILES-01` | `local_file_operations_update_filesystem_and_close_cleans_temp` | `files.rs` | 本地右栏创建/重命名/删除真实生效并递增 revision；路径穿越名被拒绝；关闭会话清理 external-open 与拖拽临时目录并移除会话，后续操作报 not found |
| `ENGINE-FILES-02` | `preview_children_is_bounded_and_reports_counts` | `files.rs` | 批量目录预览去重、按过滤/排序返回名称与总数、limit 截断标记、缺失目录错误，且路径数受 12 上限约束 |
| `ENGINE-FILES-03` | `incremental_text_edit_syncs_and_backend_search_highlights` | `files.rs` | 页级增量 UTF-16 编辑应用到 Rust 页副本并更新 revision/行指标；`(?i)` 内联标志高亮与 Rust 搜索语义一致；非法 regex 返回空；越界编辑报错 |
| `ENGINE-FILES-04` | `batched_edits_and_reload_keep_revisions_monotonic` | `files.rs` | 批量 UTF-16 编辑原子应用且只推进一次 revision；过期/缺失 revision 拒绝且页面不变；重载后页 revision 单调递增，旧客户端冲突、新 revision 可继续编辑，快照携带正确 `pageRevision` |
| `ENGINE-FILES-05` | `local_pane_listing_completes_asynchronously` | `files.rs` | 本地文件面板目录枚举在后台线程执行，后续 tick 提交条目并结束 loading 状态，不阻塞 Engine 状态锁 |
| `ENGINE-FILES-06` | `drag_stream_missing_id_reports_error_and_close_is_idempotent` | `files.rs` | 不存在的拖拽流句柄返回明确错误且 `files_drag_stream_close` 幂等；Windows 直写流句柄按会话关闭清理 |
| `ENGINE-FILES-07` | `drag_temp_dirs_are_cleaned_only_when_their_session_closes` | `files.rs` | 拖拽临时目录生命周期绑定来源会话：关闭其他会话不删除，关闭所属会话时清理 |
| `ENGINE-FILES-08` | `files_navigate_local_error_does_not_wait_for_session_lock` | `files.rs` | 本地导航在校验/枚举失败时先返回错误，不等待被其他操作占用的会话锁（慢 I/O 不持有/不阻塞会话锁） |
| `ENGINE-FILES-09` | `failed_directory_copy_cleans_staging_and_destination` / `concurrent_open_jobs_are_globally_capped` / `local_monitor_checks_run_in_background_and_report_changes` | `rsterm-fs::local`、`engine/open_jobs.rs`、`rsterm-engine::edit_monitor` 单元测试 | 目录复制失败清理暂存与目标；文件打开任务全局并发上限 8；本地编辑修改检查在后台运行且不阻塞 tick |
| `ENGINE-FILES-10` | `files_poll_external_updates_local_baseline_once` | `files.rs` | 本地外部打开文件探测在锁外读取元数据，首次确认 modified 后更新基线，后续不再重复提示 |
| `ENGINE-FILES-11` | `stalled_open_job_times_out_and_is_retained_for_result_pickup` / `actively_progressing_open_job_is_not_timed_out` / `timed_out_or_cancelled_job_cleans_late_payload_temp_dir` | `files.rs`、`rsterm-engine::file_jobs` 单元测试 | 连续 3 分钟无进展的打开任务被标记超时并上报 UI，完成结果按完成时间保留 5 分钟后回收；持续有进度的长任务不超时；迟到完成清理临时目录 |
| `ENGINE-FILES-13` | `long_running_job_completion_is_reported_before_cleanup` | `files.rs` | 运行超过结果保留窗口的打开任务完成后仍上报完成结果，清理不按创建时间淘汰 |
| `ENGINE-NET-04` | `await_reply_waits_for_slow_successful_operations` / `await_reply_reports_stopped_worker_when_channel_closes` | `rsterm-fs::sftp` 单元测试 | SFTP 桥接等待慢速成功操作并在 worker 停止时返回明确错误，不依赖整次操作固定超时 |
| `ENGINE-NET-05` | `wrong_password_emits_error_state_and_wakes_runtime` | `rsterm-connection/tests/ssh_auth_fallback.rs` | SSH 密码错误认证失败时发送 `ConnectionState::Error`、唤醒运行时 repaint 回调并将连接句柄状态从 Connecting 更新为 Error |
| `ENGINE-STORAGE-01` | `uncreatable_config_dir_fails_closed_without_writing` / `write_atomic_tightens_parent_directory_and_private_file_modes` / `successful_startup_removes_stale_migration_backups` / `failed_enable_encryption_leaves_plaintext_database_usable` / `disable_encryption_succeeds_even_if_unused_auto_key_removal_fails` | `rsterm-data` 单元测试 | 配置目录创建失败阻止写入且不覆盖数据库；Unix 目录 0700/私有文件 0600；启动成功清理旧迁移备份；启用加密失败保留明文可用，关闭加密容忍未使用 key 清理失败 |
| `ENGINE-LIFECYCLE-01` | `shutdown_drain_returns_bounded_for_stuck_tasks` | `rsterm-connection::ssh` 单元测试 | SFTP/后台任务卡住时关闭清理使用 abort + 超时上限，不会无限等待 JoinSet |
| `ENGINE-LIFECYCLE-02` | `second_instance_lock_is_rejected_and_released_after_drop` | `rsterm-data::instance_lock` 单元测试 | 主应用实例持有 `app.instance.lock` 时第二次获取被拒绝；释放后可重新获取，验证单实例启动保护与进程退出释放语义 |
| `ENGINE-SHELL-01` | `local_zsh_does_not_leak_temporary_zdotdir_to_children` | `rsterm-connection::local` 单元测试 | 本地 zsh 集成加载用户 `.zshrc` 并让子进程看到未设置的自定义 `ZDOTDIR` 原值；不泄漏临时 shim `ZDOTDIR`，同时保留用户自定义 `ZDOTDIR` 与对应启动文件 |
| `ENGINE-SHELL-02` | `local_fish_loads_config_and_emits_integration` / `fish_plan_uploads_hooks_and_launches_with_init_command` / `local_fish_plan_uses_init_command_and_cleanup_path` | `rsterm-connection::local`、`shell_integration` 单元测试 | fish 配置加载后通过 `-C "source …"` 注入事件钩子，发出 OSC 133/OSC 7，不修改 `XDG_CONFIG_HOME`/配置目录；本地与 SSH 启动计划正确且本地临时脚本按会话清理（无 fish 环境时行为测试自动跳过） |
| `ENGINE-SHELL-03` | `windows_local_plans_cover_powershell_and_cmd` / `local_bash_loads_config_and_emits_integration` | `rsterm-connection::shell_integration`、`local` 单元测试 | Windows 本地 PowerShell 启动计划使用 `-NoExit -Command` 加载临时 `.ps1` 钩子，cmd 计划注入 `PROMPT` OSC 7/133 标记且保留原提示符后缀；bash 本地真实 PTY 加载 `.bashrc` 并发出 OSC 7/133 |
| `ENGINE-DIAG-01` | `diagnostics_log_path_and_tail_follow_override_and_redact` | `diagnostics.rs` | `RSTERM_LOG_DIR` 覆盖下 Engine 返回解析日志路径；尾部按 maxLines/maxBytes 截断并脱敏密码/PEM；缺失日志返回 None |
| `ENGINE-LOCK-01` | `poisoned_state_lock_recovers_and_keeps_persisting` | `lock.rs` | 人为 panic 使 Catalog 与 Runtime 两把锁都中毒后，保存连接、bootstrap、会话读取与文件管理器打开仍可恢复执行，落盘数据在重开数据库后存在 |
| `ENGINE-LOCK-02` | `catalog_mutation_does_not_wait_for_runtime_lock` | `lock.rs` | 持住 Runtime 锁模拟长 tick 时，Catalog 连接保存仍在不等待 Runtime 锁的情况下完成并落盘，验证两锁域独立 |
| `ENGINE-CONCURRENCY-01` | `concurrent_catalog_writes_are_serialized_without_lost_updates` | `concurrency.rs` | 多线程并发切换同一连接收藏状态不丢更新（偶数次后仍未收藏）；并发保存多个不同连接全部同时存在于内存与磁盘 |
| `ENGINE-TERMINAL-01` | `terminal_frame_caches_projection_and_applies_shared_palette` | `terminal.rs` | 终端输出后帧投影缓存生效、复用相同 revision；自动着色使用共享 `SyntaxPalette` 深/浅配色；关闭开关会失效缓存并隐藏已存类别但保留单元格类别；备用屏幕不着色 |
| `ENGINE-TERMINAL-02` | `terminal_frame_revisions_are_per_session_and_config_bumps_all` | `terminal.rs` | 某终端输出只推进自身 revision，未变终端 revision 稳定；切换会影响终端帧的配置/开关后所有终端 revision 推进 |
| `ENGINE-TERMINAL-03` | `metrics_status_events_do_not_invalidate_terminal_frames` | `terminal.rs` | 注入 load/mem/cwd 变化的 metrics `Status` 后 tick 不产生 `changed_ids`/`sessions_changed`，帧 revision 不推进且共享帧投影按无变化跳过 |
| `ENGINE-TERMINAL-04` | `save_prefs_only_invalidates_frames_when_auto_highlight_changes` | `terminal.rs` | 保存语言/文件视图/更新偏好或相同配置不改变终端 revision；`terminal_auto_highlight` 实际变化才推进全部终端 |
| `ENGINE-TERMINAL-05` | `profile_changes_invalidate_only_terminals_using_that_profile` | `terminal.rs` | 相同 profile 保存不失效；修改 palette 只推进解析该 profile 的会话 revision，其他 profile 会话稳定 |
| `ENGINE-TERMINAL-06` | `session_info_exposes_stable_identity_and_activity` | `terminal.rs` | `SessionInfo` 暴露稳定名称、SSH 主机、活动命令/标题；空闲/未命名 SSH 回退 `username@host`（优先认证用户），串口未命名回退端口 |
| `ENGINE-TERMINAL-INPUT-01` | `input_routing_bypasses_state_lock` | `terminal.rs` | 全局状态锁被持有时 `send_bytes` 仍通过独立输入路由投递到连接发送端，不阻塞在 `tick()` 上 |
| `ENGINE-TERMINAL-16` | `scroll_queues_when_session_lock_is_busy` | `terminal.rs` | 会话锁被占用时 `scroll` 立即返回并把偏移排队，下一次 tick 应用并更新帧；不阻塞调用线程 |
| `ENGINE-TERMINAL-17` | `mouse_and_wheel_input_use_lock_free_route` | `terminal.rs` | 鼠标/滚轮使用缓存的 SGR/追踪协议标志经输入路由发送，持有会话锁时仍立即返回并发出正确字节 |
| `ENGINE-TERMINAL-18` | `vim_startup_ignores_private_dcs_and_answers_secondary_da` / `ignored_dcs_payload_is_not_dispatched` / `osc133_property_initial_prompt_bumps_mark` | `rsterm-terminal` 单元测试 | vim 启动时的私有 DCS 探测不返回伪造 XTGETTCAP 响应且被忽略 DCS 不进入分发；`CSI > c` 返回 `CSI >` 次级设备属性，DSR 光标查询正常响应；OSC 133 `P;Cwd=` 同步工作目录 |
| `ENGINE-TERMINAL-19` | `grapheme_combining_and_emoji_clusters_stay_in_one_cell` / `frame_projects_grapheme_clusters_and_plain_url_links` / `searches_regex_matches_with_graphemes_and_wide_cells` / `extracts_rectangular_column_selection_across_rows` | `rsterm-terminal`、`rsterm-session-core` 单元测试 | 组合音标、VS16、Emoji ZWJ 序列保持在单字素簇单元格与帧投影中；选区/搜索按完整字素处理；纯文本 URL 生成可点击链接；正则搜索覆盖 CJK/字素/宽字符 |
| `ENGINE-TERMINAL-20` | `sgr_colon_subparams_and_extended_attributes` / `private_modify_other_keys_does_not_apply_sgr_or_scorc` / `decsc_restores_full_rendition_and_1048_saves_cursor` / `missing_vt_controls_work` | `rsterm-terminal` 单元测试 | CSI 冒号子参数真彩色/下划线样式/下划线颜色/隐藏/上划线；`CSI > 4;2 m`/Kitty `u` 不误按 SGR/SCORC 执行；DECSC/1048 完整恢复；DECSTR/DECSCUSR/REP/CHT/CBT/HPA/TBC/IRM/LNM/DECALN/标题栈 |
| `ENGINE-TERMINAL-21` | `query_replies_include_decrqm_decrqss_and_xtgettcap` / `window_pixel_size_queries_use_updated_cell_metrics` / `osc_notifications_pointer_and_cwd` / `c1_8bit_controls_work_without_breaking_utf8` | `rsterm-terminal` 单元测试 | DECRQM/DECRQSS/XTGETTCAP 扩展回复；CSI 14/16 t 使用实际 cell 像素；OSC 通知/指针形状/Cwd；8 位 C1 与 UTF-8 共存 |
| `ENGINE-TERMINAL-22` | `mouse_encodings_and_private_modes` / `frame_exposes_modes_cursor_style_and_notifications` | `rsterm-terminal` 单元测试 | 鼠标 1005/1015/1016/1006 编码与模式位；焦点上报/光标样式/通知/kitty/modifyOtherKeys 帧字段 |
| `ENGINE-SHELL-04` | `local_posix_sh_loads_env_and_emits_prompt_markers` / `posix_sh_plan_uses_env_startup_and_prompt_markers` / `integration_emits_prompt_markers_and_preserves_user_env` | `rsterm-connection` 单元测试与真实 PTY | POSIX sh/dash 通过 ENV 启动脚本、恢复用户原 ENV，输出 OSC 7 与 OSC 133 A/B/D；bash/zsh/fish 输出提示符结束 B 标记 |
| `ENGINE-SHELL-05` | `local_tcsh_loads_config_and_emits_integration` / `local_xonsh_loads_config_and_emits_integration` / `local_fish_loads_config_and_emits_integration` / `local_tmux_pane_inherits_shell_integration` | `rsterm-connection::local` 真实 PTY 测试（按二进制存在性运行） | tcsh 临时 HOME shim、xonsh 额外 rc 加载用户配置、fish 3.7 包装 prompt 均加载用户配置并输出 OSC 7/133 A/B/C/D；bash/fish/zsh/sh 的 tmux 新窗格自动获得集成标记（容器内实测通过） |
| `ENGINE-SHELL-06` | `integration_loads_user_rcs_and_emits_semantic_markers` / `local_plan_uses_temp_rc_file` / `shim_restores_home_and_sources_user_config` / `remote_windows_command_uses_powershell_or_cmd_prompt` | `rsterm-connection::shell_integration` 单元测试 | xonsh/tcsh 集成脚本文本、临时 rc 计划与清理、远端 Windows PowerShell 编码命令与 cmd PROMPT 回退 |
| `ENGINE-SHELL-07` | `local_tmux_persistent_helper_survives_outer_session_close` / `installs_private_helpers_and_cleans_old_versions` / `installed_bundle_exposes_integrity_manifest` / `posix_cksum_matches_system_values` / `corrupted_hook_falls_back_to_plain_login_shell` / `runtime_base_with_spaces_and_quotes_still_runs` / `missing_entry_falls_back_to_login_shell` / `remote_bundle_quotes_spaces_and_quotes_in_runtime_base` / `rejects_symlink_runtime_base_component` / `generated_wrappers_fall_back_to_plain_login_shell_when_files_missing` / `remote_tmux_runtime_uses_versioned_private_paths_and_short_entry` / `remote_plan_prefers_stable_tmux_entry_over_session_path` | `rsterm-connection::local`、`shell_integration` 单元测试与真实 tmux/shell | 关闭外层会话后 detached tmux server 新建窗格仍收到 OSC 133/7；helper 目录/文件私有权限、版本清理与符号链接拒绝；manifest/cksum 完整性校验与损坏/缺失 helper 实际回退普通登录 shell；含空格/单引号路径可运行；远端稳定 helper 路径与回退 |
| `ENGINE-TERMINAL-23` | `sixel_graphics_places_decoded_png` / `iterm2_and_kitty_graphics_place_and_delete_images` / `kitty_chunked_transfer_and_delete_preserve_other_protocol_images` / `images_follow_scroll_regions_and_are_clamped_on_resize` / `frame_projects_images_and_visual_cursor` / `bidi_visual_cursor_column_for_rtl_row` / `apc_buffer_is_bounded_and_recovers_after_overflow_or_abort` | `rsterm-terminal`、`frame` 单元测试 | Sixel 解码为 PNG；iTerm2/Kitty 图片放置、Kitty OK 回复与按 id 删除；帧投影图像引用与 RTL 视觉光标列 |
| `ENGINE-TERMINAL-24` | `images_survive_scrollback_reflow_and_checkpoint_frames` / `alternate_screen_isolation_and_ed2_ed3_image_lifecycle` / `scrollback_trim_releases_scrollback_image_placements` / `duplicate_content_is_stored_once_and_placements_are_bounded` / `unique_image_bytes_are_bounded_by_evicting_old_references` / `lru_eviction_keeps_recently_touched_placements` / `shared_image_budget_caps_total_bytes_across_screens` / `terminal_sessions_and_ports_share_engine_image_budget` / `erase_rect_removes_overlapping_multi_row_image` / `clipped_multi_row_image_keeps_negative_viewport_row` / `terminal_frame_references_images_and_fetches_blob_by_content_id` / `encodes_bidi_rows_and_image_references` | `rsterm-terminal`、`rust_lib_rsterm` Engine 集成、`rsterm-server::wire` 单元测试 | 图像内容去重与数量/字节上限；LRU 淘汰与跨会话/端口共享字节预算；滚动缓冲保留/淘汰、reflow、备用屏隔离、ED2/ED3 与矩形重叠擦除、部分可见多行负行裁剪；帧仅携带引用并由 Engine 内容 id 取图；Web 紧凑帧编码 `imageId`/`bidiRows` |
| `ENGINE-TERMINAL-25` | `ltr_rows_do_not_build_layout` / `rtl_layout_maps_columns_and_runs` / `mixed_rtl_digits_and_ltr_keeps_visual_runs` / `wide_rtl_cells_keep_single_logical_mapping` / `styles_brackets_and_combining_text_keep_consistent_mapping` / `bidi_isolate_controls_do_not_break_row_layout` / `frame_exposes_bidi_row_mapping` / `frame_projects_bidi_mapping_for_visible_scrollback_rows` / `frame_projects_images_and_visual_cursor` | `rsterm-terminal::screen::bidi`、`frame` 单元测试 | Rust BiDi 行布局生成视觉/逻辑列映射与视觉顺序 run；LTR 行快速跳过；混合数字/ASCII、宽字符、多套样式/括号/组合音标、BiDi 隔离控制与滚动缓冲 RTL 行映射及帧投影回归 |
| `ENGINE-MEMORY-01` | `user_scrollback_line_limit_is_fully_retained` / `memory_diagnostics_reports_structured_engine_domains` / `memory_report_tracks_scrollback_images_and_hidden_caches` / `hidden_terminal_caches_are_released_after_frame_request_expires` / `entry_indices_filter_and_sort_without_cloning_entries` / `web_frame_cache_evicts_oldest_frames_over_byte_budget` / `bounded_connection_queue_applies_backpressure_without_dropping` | `rsterm-terminal`、`rsterm-session-core`、`rust_lib_rsterm` Engine 集成、`rsterm-server`、`rsterm-connection` 单元测试 | 完整保留用户设置的可回看行数（不设滚动缓冲字节上限）；结构化诊断覆盖终端/文件/编辑器/连接队列与会话明细（含 BiDi 行缓存与滚动缓冲容量）；目录列表只保存规范条目与索引；隐藏终端释放帧/行缓存；Web 序列化帧 LRU 字节预算且在帧被淘汰后按已记录 revision 跳过重复编码/保留按需回载；连接输出 32 事件/64 KiB burst 有界背压与队列快照不丢字节 |
| `FLUTTER-MEMORY-01` | `weighted LRU evicts least-recently-used and oversized entries` / `weighted LRU notifies evicted and cleared values` / `terminal glyph layout cache stays bounded and clears on unmount` / `memory diagnostics opens as an About subpage and returns` / `memory diagnostics DTO preserves 64-bit counters and session rows` | `flutter/test/terminal_lru_cache_test.dart`、`terminal_surface_test.dart`、`settings_ui_test.dart`、`web_json_codec_test.dart` | 加权 LRU 淘汰/超大条目跳过并回调释放 TextPainter；终端字形缓存受限并在卸载/字体变化清理且更新客户端计数；图像移除时释放预留/解码 token 并在绘制后释放 TextPainter；任务切换器关闭释放截图；关于页进入内存诊断二级页面并渲染各分区与 Web/客户端缓存，返回后回到关于页；Web JSON codec 保留 64 位计数与会话明细 |
| `WEB-IMAGE-01` | `terminal_image_blob_supports_etag_head_and_auth_header` / `terminal_image_endpoint_requires_auth_and_validates_parameters` / `terminal_image_etag_changes_with_content` | `crates/rsterm-server/tests/web_server/terminal_image.rs`、`auth.rs`、`main.rs` 单元测试 | 真实本机终端输出 Sixel 后通过 `/api/terminal-image` 取回 PNG 二进制；校验认证、参数校验/404、`image/png`、ETag/If-None-Match 304、HEAD 无 body 与 `Cache-Control: immutable` |
| `FLUTTER-TERMINAL-07` | `decodes compact columnar terminal frames` | `flutter/test/terminal_frame_wire_test.dart` | Web 紧凑帧解码图像引用（id/imageId）与 `bidiRows` 映射/run 字段 |
| `FLUTTER-BIDI-01` | `maps visual clicks to logical cells and back on RTL rows` / `maps logical selection and search spans to visual columns` / `non-contiguous visual spans are returned for mixed RTL/LTR ranges` / `bidi rows map mouse selection to logical columns but keep raw mouse reports` | `flutter/test/terminal_bidi_test.dart`、`terminal_surface_test.dart` | 视觉点击↔逻辑列映射、选区/搜索高亮视觉 span 转换与非连续混合 RTL/LTR 高亮；RTL 行鼠标本地选择按逻辑列提交而应用鼠标上报保留原始视觉坐标；含 run 的 RTL 行绘制路径回归 |
| `FLUTTER-IMAGE-01` | `terminal fetches content-addressed images once and caches them` / `global decoded image pixel budget reserves and releases` | `flutter/test/terminal_surface_test.dart`、`terminal_image_budget_test.dart` | 帧出现图像放置时按内容 id 通过桥接异步取图，重复放置同一内容只请求/解码一次并缓存；解码像素预算全局预留/释放及会话销毁清理回归 |
| `ENGINE-TERMINAL-07` | `bounded_drain_schedules_immediate_wake_for_backlog` | `terminal.rs` | 超过单 tick 字节预算的输出按顺序保留，首次 tick 只处理预算内数据并立即触发后续唤醒；排空后不再重复唤醒 |
| `ENGINE-TERMINAL-08` | `session_locks_are_independent` | `terminal.rs` | 持有一个终端的会话锁时，另一个终端的帧投影仍可立即完成，不等待无关会话锁 |
| `ENGINE-TERMINAL-09` | `parallel_tick_advances_multiple_dirty_terminals` | `terminal.rs` | 多个脏终端由并行 tick 推进，返回的 `changed_ids` 仍保持稳定会话顺序 |
| `ENGINE-TERMINAL-10` | `parallel_tick_does_not_wait_for_busy_unrelated_session` | `terminal.rs` | 一个终端锁被占用时，并行 tick 仍能推进另一个脏终端并使其帧更新 |
| `ENGINE-TERMINAL-11` | `published_frame_snapshot_read_bypasses_session_lock` | `terminal.rs` | 首次取帧发布不可变快照后，重复取帧在会话锁被占用时仍能立即返回当前 revision 快照 |
| `ENGINE-TERMINAL-12` | `dirty_row_projection_reuses_unchanged_rows` | `terminal.rs` | 仅修改一行时行级投影缓存复用其余未变化行，输出内容正确 |
| `ENGINE-TERMINAL-13` | `closed_connection_removes_session_and_reports_closed_id` | `terminal.rs` | 连接 Clean Close 后同一 tick 移除会话并上报 `closed_ids`，会话列表更新为空 |
| `ENGINE-TERMINAL-14` | `session_numbers_are_stable_and_reuse_smallest_free_number` | `terminal.rs` | 已打开会话编号保持不变；关闭中间编号后新会话复用最小空闲编号 |
| `ENGINE-TERMINAL-15` | `closing_focused_session_focuses_nearest_above` | `terminal.rs` | 关闭当前聚焦会话后焦点落到相邻上方会话；关闭第一个会话时落到下一个会话 |
| `ENGINE-TERMINAL-18` | `session_reorder_updates_order_and_preserves_numbers` | `terminal.rs` | 会话重排更新投影顺序且编号保持不变；越界索引夹到末尾，未知会话报错且顺序不变 |
| `ENGINE-PERF-01` | `parallel_tick_smoke_measures_four_terminals` | `perf.rs` | 4 个脏终端并行 tick 均按稳定顺序返回变化，并输出本地耗时快照 |
| `ENGINE-PERF-02` | `auto_color_budget_smoke_measures_large_log_output` | `perf.rs` | 大段日志输出按自动着色行预算处理并保留 backlog 立即唤醒，输出本地耗时快照 |
| `ENGINE-PERF-03` | `long_wrapped_history_scroll_and_search_smoke` | `perf.rs`、`scripts/bench-memory.sh` | 长折行历史在按需物化后进行滚动与搜索，断言视图/搜索正确并输出耗时与内存诊断快照；`bench_eight_session_histories` 手动 release 基准覆盖 8 会话 × 5000 dense 行并输出 RSS/统计 |
| `ENGINE-PERF-04` | `yes_like_burst_drains_without_quadratic_trimming` | `perf.rs` | 64 KiB `y\n` 极短行突发在单 tick 内完成并按配置裁剪到 5000 行历史，验证滚动缓冲前缀索引/脏队列不再二次退化并输出耗时快照 |
| `WEB-RPC-03` | `memory_diagnostics_rpc_includes_web_cache_projection` | `crates/rsterm-server/tests/web_server/rpc.rs` | Web `memoryDiagnostics` 返回服务端帧缓存预算/条目、投影计数、会话明细与合计字节，且结构扁平可直接由共享 codec 解码 |
| `ENGINE-LOCK-03` | `metadata_stores_do_not_depend_on_runtime_lock` | `lock.rs` | 持有 Runtime 锁时，文件打开任务与主机密钥提示读取仍可立即完成 |

> 说明：矩阵只列出“风险级集成用例”；对应模块内还有既有单元测试（例如长轮询 generation/limiter、锁 Helper、持久化加密/迁移/批量回滚、Web 帧缓存复用/80x200 紧凑编码、选区软换行/滚动缓冲等），全量门禁仍必须执行 `cargo test --workspace`。本轮新增/强化的底层单元测试包括 `drain_limited_preserves_order_and_reports_backlog`（`rsterm-connection`）、`callback_listeners_receive_wake_notifications` / `dirty_sessions_merge_and_drain_once` / `closed_stream_listener_is_removed`（`rsterm-engine::runtime_wake`）、`engine_wake_interrupts_tick_wait`（`rsterm-server`）、`tick_pool_runs_jobs_concurrently`（`rsterm-engine`）、`dirty_auto_rows_tokenize_from_snapshot_and_apply` / `dirty_auto_jobs_tokenize_scrollback_rows_without_sync_flush`（`rsterm-terminal`）、`row_cache_invalidates_when_osc_palette_override_changes`（`rsterm-terminal::frame`）、`provider_panic_settles_complete_state` / `reset_reuses_slot_without_queuing_abandoned_entries`（`rsterm-highlight`）、`session_numbers_allocate_smallest_free_and_cap_at_255`（`rsterm-engine`）、`pty_eio_read_is_treated_as_shell_exit` / `local_shell_exit_emits_closed_state`（`rsterm-connection`）、`theme registers semantic colors for both brightness modes` / `android keeps Skia fallback for settings rendering stability`（`app_tokens_test.dart`）、`dirty_auto_jobs_respect_per_tick_row_budget` / `dirty_auto_jobs_do_not_report_backlog_when_all_rows_fit_budget` / `row_cache_is_bounded_for_very_large_grids`（`rsterm-terminal`）、`copy_local_dir_rejects_symlink_directory_loops` / `private_temp_dir_uses_owner_only_permissions_and_can_be_removed`（`rsterm-engine`）、`cida_layout_has_parent_and_child_offsets` / `cida_rejects_empty_children`（`rsterm-platform::dnd`）、`file drag DTO round-trips Windows shell id list bytes`（`web_json_codec_test.dart`）、`reply_sftp_gone_fails_pending_requests`（`sftp_endpoint` 新请求分支：`FileProbe`/`OpenReadStream`/`ReadStream`）、`terminal_confirm_copy_and_paste_default_to_enabled_and_roundtrip` / `default_profile_uses_function_key_layout` / `migrate_v8_switches_default_profile_to_function_keys`（`rsterm-data`）、`summarizes_common_errors_without_protocol_details`（`rsterm-engine::file_errors`）、`locale catalogues keep top-level keys unindented`（`l10n_test.dart`）、`shutdown_drain_returns_bounded_for_stuck_tasks`（`rsterm-connection::ssh`）、`sidebar files poll does not overlap while a fetch is pending` / `files_navigate_local_error_does_not_wait_for_session_lock`（异步轮询/导航锁边界）、`scroll_queues_when_session_lock_is_busy` / `mouse_and_wheel_input_use_lock_free_route`（输入快路径）、`auth_limiter_throttles_failures_and_resets_after_window` / `keep_alive_respects_request_count_and_lifetime_caps`（Web 限速与连接上限）、`request_body_uses_idle_timeout_instead_of_total_age` / `stalled_request_body_hits_idle_timeout`（Web 请求体空闲超时）、`files_poll_external_updates_local_baseline_once` / `stalled_open_job_times_out_and_is_retained_for_result_pickup` / `long_running_job_completion_is_reported_before_cleanup`（外部打开探测与打开任务超时/结果保留）、`await_reply_waits_for_slow_successful_operations` / `await_reply_reports_stopped_worker_when_channel_closes`（SFTP 桥接等待）、`session_reorder_updates_order_and_preserves_numbers`（会话重排投影与稳定编号）、`active sessions can be dragged to a new order` / `task switcher long press drag animates and reorders sessions`（侧栏与多任务顺序拖拽）、`dark terminal status bar fills width and matches terminal bg`（暗色监视条配准）、`compact full keyboard keeps shift and backspace proportional` / `full virtual keyboard suppresses system IME until special layout`（紧凑虚拟键盘与全键盘 IME 抑制）。`scripts/check-engine-boundary.sh` 用于验证已抽离边界（无 FRB 依赖、帧/自动着色与文件/文本/会话辅助不回流到 API 层）。

### 3.3 Flutter 契约/单元测试（与集成矩阵配套）

| 用例 ID | 测试函数 | 文件 | 验证内容 |
|---------|----------|------|----------|
| `FLUTTER-WIRE-01` | `decodes compact columnar terminal frames` / `handles missing/short columns and legacy object cells` / `decodes an 80x200 compact frame without eager cell objects` | `flutter/test/terminal_frame_wire_test.dart` | 列式紧凑格式与旧对象格式兼容、缺列/短数组边界、列访问器与兼容 `cells[index]` 按需物化、80x200 帧 TypedData 解码基准 |
| `FLUTTER-SELECT-01` | `terminal sends hardware input and copies the mouse selection` | `flutter/test/terminal_surface_test.dart` | 异步 `selectionText` 契约下鼠标选区与复制成功；Web bridge 契约测试校验 `selectionText` RPC 存在 |
| `FLUTTER-CLIPBOARD-01` | `osc 52 clipboard writes respect the copy confirmation switch` / `osc 52 clipboard writes confirm by default` / `multiline paste confirmation respects the paste switch` / `multiline paste confirmation can be accepted` / `terminal behavior dialog switches persist preferences` | `flutter/test/terminal_surface_test.dart`、`settings_ui_test.dart` | 复制/粘贴确认开关默认开启；关闭后 OSC 52 写入和多行粘贴直接执行，开启时仍弹窗确认；设置页开关保存偏好 |
| `FLUTTER-DIAG-01` | diagnostics 文案/导出/编辑器 IPC 往返 | `flutter/test/diagnostics_test.dart` | 诊断路径/脱敏尾部来自后端的结果展示、无摘录提示、私有导出权限/唯一命名、编辑器 IPC `diagnostics_log_path`/`diagnostics_log_tail` 往返 |
| `FLUTTER-PREVIEW-01` | `grid preview budgets stay bounded and remote is stricter` | `flutter/test/file_preview_policy_test.dart` | 网格预览预算远端 2/本地 6、单批路径上限 12、条目上限与远端延迟触发约束 |
| `FLUTTER-EDITOR-01` | `incremental page metrics match a full rescan after edits` / `large page single-key edit only scans the affected line region` / `wrap metrics updates row tops without full page recompute` | `flutter/test/editor_page_metrics_test.dart` | 增量行/列指标与全量重算一致；2 MiB 页码单键仅扫描受影响行片段；wrap row/Fenwick 行顶更新与逻辑行定位 |
| `FLUTTER-EDITOR-02` | `first batched edit uses the revision from FileOpenData` / `failed edit sync keeps queue dirty and blocks save` | `flutter/test/text_editor_virtual_test.dart` | 重新附着的编辑器使用 `FileOpenData.pageRevision` 作为首个批量编辑期望值；批量同步失败保留队列并阻止保存，成功后清 dirty |
| `FLUTTER-EXIT-01` | `notification exit closes sessions and exits when no documents dirty` / `notification exit stays running when dirty document close is cancelled` / `notification exit proceeds after dirty document is confirmed closed` | `flutter/test/notification_exit_test.dart` | Android 通知退出走未保存文档确认；取消时保持 `shuttingDown=false` 且不退出，确认关闭后才关闭会话并退出 |
| `FLUTTER-IPC-01` | `closing editor connection finishes pending close-handshake immediately` | `flutter/test/editor_ipc_lifecycle_test.dart` | 编辑器在主端等待关闭确认期间断连时，握手立即按取消完成，不阻塞到 30 秒超时 |
| `FLUTTER-IPC-02` | `editor close handshake times out with a bounded wait` | `flutter/test/editor_ipc_lifecycle_test.dart` | 编辑器不响应关闭握手时在指定超时内返回取消并写入警告日志，不无限等待 |
| `WEB-AUTH-04` | `repeated_failed_auth_is_rate_limited_without_locking_out_valid_token` | `crates/rsterm-server/tests/web_server/auth.rs` | 连续错误 token 登录触发 HTTP 429 限速，合法 token 仍可登录；配合单元测试验证窗口重置与连接请求/生命周期上限 |
| `FLUTTER-POLL-01` | `sidebar files poll does not overlap while a fetch is pending` | `flutter/test/sidebar_views_test.dart` | 侧栏异步轮询请求未返回时，定时器不会叠加第二次请求；返回后正常渲染 |
| `FLUTTER-SESSION-01` | `session identity shows host once and never shows a dynamic activity` / `secondary line prefers activity when busy and cwd when idle` / `unnamed connection titles use username@host fallback` / `saving a connection allows an empty name` | `flutter/test/session_label_test.dart`、`connection_editor_test.dart` | 会话首行稳定身份 `Name(IP)`/`username@host`、第二行活动优先/空闲路径；未命名连接列表回退；保存连接可留空名称；Activity 页与任务切换器同步展示 |
| `FLUTTER-SESSION-02` | `active sessions can be dragged to a new order` / `task switcher long press drag animates and reorders sessions` | `flutter/test/sidebar_views_test.dart` | 侧栏活动会话拖拽重排且普通点击仍聚焦会话；多任务切换器长按拖拽卡片、使用动画重排且不误触选择，两处共享同一会话顺序 |
| `WEB-RPC-02` | `session_reorder_rpc_updates_shared_order` | `crates/rsterm-server/tests/web_server/rpc.rs` | Web `reorderSession` RPC 更新共享会话顺序并拒绝未知会话 |
| `FLUTTER-TERMINAL-01` | `wide fallback glyphs are centered without horizontal stretching` / `oversized glyphs are compressed to stay inside their cells` | `flutter/test/terminal_glyph_layout_test.dart` | 宽 CJK 字形保持自然比例居中、仅超宽字形按需压缩 |
| `FLUTTER-TERMINAL-02` | `full keyboard emits text, modifiers and symbols` / `special keyboard compacts function and arrow keys into three rows` / `special function strip scrolls by touch drag and mouse wheel` / `full keyboard top strip exposes useful keys and scrolls` / `virtual keyboard defaults to function keys` / `compact full keyboard keeps shift and backspace proportional` | `flutter/test/virtual_keyboard_test.dart`、`flutter/test/models_nullable_copy_test.dart` | 虚拟键盘默认功能键布局；全键盘/功能键/符号层/修饰键与窄屏无溢出；紧凑布局全键盘高度受控，Shift/删除键宽度不超过字母键 1.4 倍且退格为矢量图标，空格缩窄且 Ctrl/Alt 位于底部，顶栏常用功能键横向滚动支持触摸拖动与鼠标滚轮；功能键布局三行高度、无空格/回车、F 键顶栏、Esc/Tab 分居两行最左、Ctrl 不在顶栏、方向键两行倒 T 与修饰键回调 |
| `FLUTTER-TERMINAL-04` | `full virtual keyboard suppresses system IME until special layout` | `flutter/test/terminal_surface_test.dart` | 触摸模式打开全键盘时抑制系统 IME（点击终端不触发 `TextInput.show`）；物理键盘字符/退格仍可直接编码发送；切换到功能键布局恢复系统 IME，再切回全键盘重新抑制 |
| `FLUTTER-TERMINAL-05` | `modifyOtherKeys, kitty keyboard, app keypad and F13-F24 encodings` / `mouse reporting captures right click and shift right opens terminal menu` / `shift drag overrides mouse reporting for local selection` | `flutter/test/terminal_input_test.dart`、`terminal_surface_test.dart` | modifyOtherKeys/Kitty 键盘/应用小键盘/F13–F24 编码；应用捕获鼠标时右键转发、Shift+右键弹出终端菜单；Shift+拖动在鼠标捕获时仍进行本地选择 |
| `FLUTTER-TERMINAL-06` | `decodes compact columnar terminal frames` / `every generated DTO has a complete camelCase codec` | `flutter/test/terminal_frame_wire_test.dart`、`web_json_codec_test.dart` | Web 列式帧新增字素簇/下划线颜色列与帧模式字段解码，DTO/codec 字段完整同步 |
| `FLUTTER-TERMINAL-03` | `dark terminal status bar fills width and matches terminal bg` | `flutter/test/terminal_surface_test.dart` | 暗色主题下终端状态监控条横向铺满终端面板且背景色与当前终端 Profile 一致，不出现居中窄条或两侧异色区域 |
| `FLUTTER-WAKE-01` | `runtime wake stream triggers an immediate tick` / `a wake during an in-flight tick runs one more tick` | `flutter/test/runtime_wake_test.dart` | 运行时唤醒事件立即触发 tick；tick 进行中收到的唤醒不会丢失，完成后补跑一次 |
| `FLUTTER-FRAME-01` | `async terminal frame polling coalesces in-flight updates` | `flutter/test/terminal_surface_test.dart` | 主终端异步取帧期间的新刷新只标记待处理而不重复发起请求，前一次返回后再拉取最新帧 |
| `FLUTTER-DRAG-01` | `virtual file stream pumps chunks, closes sink and releases handle` / `virtual file stream reports read errors to the sink` / `virtual file stream stops on cancel and closes the stream handle` / `unsupported virtual-file platforms release stream handles` / `virtual file stream slices large chunks into bounded sink writes` | `flutter/test/file_drag_stream_test.dart` | Windows 虚拟文件流式拖出按块送入 sink、EOF 关闭并释放句柄；读取错误上报 sink；取消时停止拉取并关闭句柄；大块拆成 16 KiB 有界 sink 写入并让出事件循环；非 Windows 平台拒绝虚拟文件并释放已登记句柄 |
| `FLUTTER-DRAG-02` | `folder rows keep drag sources in every file view` | `flutter/test/files_page_drag_test.dart` | 文件管理器列表/详情/网格视图中文件夹行与普通文件行都挂载拖拽源，避免文件夹无法拖出或内部拖放 |
| `FLUTTER-SIDEBAR-01` | `pointer sidebar long press does not open touch sheet` / `touch sidebar long press opens touch actions sheet` / `sidebar double-click path edits and copies current path` / `sidebar touch menu renames and deletes file` / `sidebar files renders initial data after async poll` / `embedded home shows workbench shortcuts, session and top connections` / `workspace quick start renders as one unified action panel` | `flutter/test/sidebar_views_test.dart`、`flutter/test/file_entry_tile_test.dart` | pointer 模式长按不弹触屏底部面板且窄侧栏无横向滚动；touch 模式长按打开底部操作面板并支持重命名/删除等操作；双击路径进入编辑，更多菜单可复制当前路径；侧栏文件行保持 38px 紧凑高度；首页工作台仅展示快捷入口、当前会话与最多 4 条最近/收藏连接，并可跳转查看全部、命令、文件与监视；工作台底部固定设置入口；工作区快速开始三个入口在同一面板内宽屏横排、窄屏纵排 |

### 3.4 发布产物运行时冒烟（仅 Release）

以下冒烟由 `Release` workflow 通过 `reusable-build.yml` 的 `run_smoke: true` 开启，针对**真实打包产物**执行；普通 develop/RC/master 门禁只做构建与静态资产检查，不重复运行：

| 脚本 | 覆盖 | 验证内容 |
|------|------|----------|
| `scripts/smoke-linux-desktop.sh {bundle\|tarball\|deb\|appimage}` | Linux 桌面 bundle、tar.gz、.deb、AppImage | 在 `xvfb` 下启动真实应用壳（初始化 Rust/Engine、locale、controller、主界面、编辑器 IPC），首帧或 5 秒无头显示回退后输出 `RSTERM_SMOKE_OK`；`.deb` 额外校验 `/usr/bin/rsTerminal` 启动脚本与 `.desktop` 入口后运行二进制 |
| `scripts/smoke-windows.ps1 -Kind {bundle\|portable-zip\|installer}` | Windows bundle、portable zip、安装器 | 解压/静默安装后执行 `--smoke-test --smoke-test-marker <file>`，校验进程退出码与启动标记文件（参数正确引用含空格路径），安装器随后静默卸载 |
| `scripts/smoke-web.sh {tarball\|appimage}` | Web 服务端 tarball 与 AppImage | 启动真实 `rsterm-server` 临时回环端口，验证 `/healthz`、未认证 403、登录 Cookie、`/api/state`、首页与 `flutter_bootstrap.js`、`webPoll` RPC |

Android CI 构建与 Release 资产由 `scripts/check-apk-contents.sh` 校验：release APK 检查 `lib/<abi>/libapp.so`，`ANDROID_RELEASE=false` 的 debug APK 检查 `assets/flutter_assets/kernel_blob.bin`；两者都要求包含 `librust_lib_rsterm.so`、引用 `rust_lib_rsterm` 且不残留 `libUNKNOWN.so`。

本地复现（已有构建产物时）：

```bash
./scripts/smoke-linux-desktop.sh tarball dist/rsTerminal_<version>_linux-x64.tar.gz
./scripts/smoke-linux-desktop.sh appimage dist/rsTerminal_<version>_linux-x86_64.AppImage
./scripts/smoke-web.sh tarball dist/rsTerminal-web_<version>_linux-x64.tar.gz
./scripts/smoke-web.sh appimage dist/rsTerminal-web-server_<version>_linux-x86_64.AppImage
pwsh ./scripts/smoke-windows.ps1 -Kind portable-zip -Path dist\rsTerminal_<version>_windows-x64-portable.zip
```

## 4. 夹具隔离与稳定性约定

### 4.1 Web 集成测试

`support/mod.rs` 提供统一夹具，新增用例不得自行复制出第二套环境初始化逻辑：

- `TestEnv`：为每个用例创建独立的 `root/`、`home/`、`config-root/`、`web/`；通过 `HOME`、`XDG_CONFIG_HOME`、`APPDATA`、`LOCALAPPDATA` 等环境变量把配置与日志锁定在临时目录内；`WEB-PERSIST-01` 还会断言 `bootstrap.configDir` 位于该临时根下，防止隔离失效后误写真实用户配置。
- `TestServer`：启动真实 `rsterm-server` 子进程，固定传入 `--bind 127.0.0.1:0`，从 stdout 的 `listening on http://...` 行解析实际端口；启动失败时在 panic 中附带捕获的 stdout/stderr；`Drop` 负责 `kill` + `wait`，避免遗留进程。
- 环境变量清理：启动子进程前移除继承的 `RSTERM_WEB_*`（含 `RSTERM_WEB_SECURE_COOKIE`）、`RSTERM_DB_PASSWORD`、日志容量覆盖等变量，再注入用例显式要求的变量，避免宿主环境污染测试。
- `http_request` / `rpc_raw` / `rpc_ok`：用标准库 `TcpStream` 发送真实 HTTP/1.1，客户端连接/读写均设置超时；断言失败时输出状态码、响应体或完整响应，便于 CI 定位。
- 目录 mtime 造成异步刷新时，测试先通过 `filesNavigate` 同步加载左右栏，建立确定的缓存版本，再启动长轮询；不使用固定 `sleep` 等待“应该已经编译/加载完成”。
- 并发的长轮询限流用例使用 `Barrier` 同时发起请求，并以“1 个成功 + 4 个 503”的不变量断言，而不是假设某个客户端先到。
- 需要等待子进程事件时使用 `mpsc::Receiver::recv_timeout` 与明确上限；需要等待限流槽位释放时在有限截止时间内轮询重试，避免无限阻塞。

### 4.2 Engine 集成测试

- 每个用例通过 `TempDir` 创建唯一配置目录；`test_engine()` 使用公开的 `Persist::open_in_dir` 打开真实 SQLite，不使用进程级 `SHARED_STATE`，因此多个用例可并行运行互不干扰。
- 测试结束由 `TempDir::drop` 清理目录；文件锁随 `Persist` 释放，避免残留锁阻止后续用例。
- 并发行为用真实线程 + `Barrier` 并发执行，断言“最终状态/持久化结果”这类稳定性不变量，而不是断言线程调度顺序。
- 锁中毒用例显式触发 panic 并断言 `Mutex::is_poisoned()`，随后继续通过 Engine API 验证恢复与持久化。
- 不访问真实 `~/.ssh`、真实远端主机或用户目录；涉及 SSH 的内容使用伪造主机名/本地临时文件，或放入单元测试的可注入路径。

## 5. 运行与复核

定向运行（开发时快速迭代）：

```bash
cargo test -p rsterm-server --test web_server
cargo test -p rust_lib_rsterm engine::integration_tests
```

只跑某一个用例：

```bash
cargo test -p rsterm-server --test web_server long_poll_limiter_returns_503_and_releases_slot -- --nocapture
cargo test -p rust_lib_rsterm engine::integration_tests::concurrent_catalog_writes_are_serialized_without_lost_updates -- --nocapture
```

提交前完整门禁（与 CI 对齐）：

```bash
cargo fmt --all -- --check
cargo check --workspace --all-targets
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps
```

出现疑似偶发失败时，对集成目标重复运行确认稳定性：

```bash
for i in $(seq 1 20); do
  cargo test -p rsterm-server --test web_server || exit 1
  cargo test -p rust_lib_rsterm engine::integration_tests || exit 1
done
```

CI 中 `cargo test --workspace` 已经包含上述两个集成测试目标；Flutter 契约/Widget 测试在 Flutter 质量任务中单独执行。

## 6. 新增集成测试清单

1. **先定风险与用例**：在本文矩阵登记新用例 ID（`AREA-SUBJECT-NN`）、测试函数名、验证不变量；若涉及路线或问题项，同步更新 `roadmap.md` 的目标/验收；功能完成后压缩进 `features.md`。
2. **选对层级**：纯逻辑放单元测试；需要真实 Engine + SQLite/文件系统语义放 `engine/integration_tests/`；需要验证 HTTP 协议、真实进程初始化/重启/进程锁放 `web_server/`。
3. **复用夹具**：Web 用例只用 `support/` 的 `TestEnv`/`TestServer`/HTTP/RPC helper；Engine 用例只用 `integration_tests/mod.rs` 的 `TempDir`/`test_engine`/`local_connection`。
4. **保持隔离**：不连接真实外网、不用固定端口、不读写 `~/.ssh` 或真实配置目录；新增文件/目录必须放在测试临时根下。
5. **明确失败信息**：断言包含关键状态/响应体；复杂流程拆成多个断言并附上下文（如 session id、状态码、错误消息）。
6. **稳定性审查**：避免依赖固定 `sleep`、线程完成顺序或系统时间；需要等待时使用通道/屏障/带截止时间的轮询。用例应可重复、可并行、可清理。
7. **同步文档与门禁**：更新本文矩阵；运行定向、全量 Rust 门禁与相关 Flutter/Web codec 检查。

## 7. 与开源工程实践对齐

成熟开源项目通常不会只用“跑通一遍”的脚本，而是按测试金字塔组织，并把协议边界与进程生命周期纳入集成测试：

- **Cargo 标准集成测试**：`tests/` 下每个文件/目录是独立测试 crate，只能通过公开 API 或真实二进制验证行为。Rust 生态常用 `assert_cmd`、`tempfile`、`predicates` 等辅助工具；本项目为不引入额外依赖，在 `support/` 中实现了等价的子进程/临时目录/HTTP 断言辅助。
- **HTTP 服务双路径**：框架型项目（如 Axum/Tower 生态）常用 `ServiceExt::oneshot` 在进程内测试路由，同时保留真实监听端口/真实二进制测试覆盖连接生命周期、超时与重启；Go 项目常用 `net/http/httptest`，Python 项目常用 `pytest` 的 `tmp_path` + `TestClient`/子进程夹具。本项目的 Web 服务使用自研极简 HTTP 层，因此选择黑盒真实进程 + 临时回环端口，验证解析、认证、连接关闭与子进程重启等真实路径。
- **临时目录与完全隔离**：SQLite/配置类应用通常在测试中使用独立数据库/配置目录，并通过 `HOME`/`XDG_*`/`APPDATA` 把库和缓存引导到临时根；测试同时断言实际配置路径位于临时根，防止环境隔离配置失效后污染开发者数据。
- **进程级持久化与锁测试**：不仅在同一进程内重开句柄，还通过“停止/重启真实进程”和“保留第一个进程时启动第二个进程”验证持久化与单写者锁；并发正确性用屏障让线程同时起跑，再用可重复的不变量（奇偶性、记录数量、重开数据库后可见性）判定，而不是依赖调度顺序。
- **故障与异常路径显式注入**：锁中毒、超限、空/坏参数、只读第二实例等异常分支与成功路径同等重要；复杂的长耗时 I/O 或 SFTP 故障，优先通过可注入边界/本地 mock 服务构造确定性场景，不用真实网络碰运气。
- **可维护的测试基础设施**：夹具、启动/清理生命周期、HTTP/RPC 客户端集中管理；测试命名和文档矩阵映射到风险项；CI 失败时能从断言与日志直接定位是认证、锁、限流还是投影逻辑；对疑似 flaky 用例用重复运行与超时上限排查，而不是加大随机 `sleep`。

## 8. 当前边界与后续工作

以下内容尚未由当前集成测试覆盖，继续在 [roadmap.md](roadmap.md) 的 `R2-9` / `R4-11` 等条目跟踪：

- 浏览器端到端测试（Flutter Web 真实渲染 + WebSocket/长轮询交互）与 Flutter Widget 全链路；Web bridge 选区文案逐字对比当前由同一 Rust RPC 与共享选区单测/契约测试覆盖，尚无浏览器 E2E；
- 编辑器 200 MiB 大文件/2 MiB 整页的跨端正式基准（当前已有增量扫描/折行/增量同步回归与 2 MiB 页单键局部扫描测试，历史上 512 KiB 单键 136 code unit/约 173 µs 本地 Dart VM 记录，尚未纳入固定基准流水线；原 `ISSUE-002` 已验收归档，见 [archive/v1.2-review.md](archive/v1.2-review.md)，正式基准继续归 `R4-11`）；
- 可通过测试钩子稳定注入“慢数据库/慢 SFTP/慢挂载”以直接测量全局状态锁等待与 UI 帧延迟的基准测试；
- SFTP 断点续传、覆盖失败恢复、取消/并发 4 路上限的本地 mock 故障注入集成测试；网格预览在真实/伪 SFTP 上的并发取消与请求计数 Widget 测试（后端批量上限与前端预算已有单测/集成测，见 `ISSUE-007`）；
- 大规模多客户端帧长跑性能/内存基准（80x200 debug 编码约 20.5ms/464KB，Dart VM 列式解码约 1.4~1.9ms，待固定基准流水线，见 `ISSUE-004`/`R4-11`）；
- Windows/macOS 运行时 CI 与平台锁语义验证、覆盖率报告、fuzz/基准流水线的固定化运行。
