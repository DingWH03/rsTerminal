# ADR-0007: 主机监视采样、历史窗口与侧边栏布局

- 状态：Accepted
- 日期：2026-12-27
- 相关代码：`crates/rsterm-remote/src/{local.rs,agent.sh,protocol.rs,status.rs}`、`crates/rsterm-connection/src/ssh.rs`、`flutter/rust/src/api/engine/{monitor.rs,dto.rs}`、`flutter/lib/src/features/monitor/monitor_view.dart`、`flutter/lib/src/features/terminal/terminal_status_bar.dart`

## 背景

需要为本地与 SSH 会话显示近实时性能曲线、磁盘占用和网络负载；初版监视页包含与曲线重复的实时卡片，磁盘列表每项嵌套卡片占用空间且只采集根挂载点，无法覆盖 LVM/LUKS/多分区，SSH 启动命令仍强制 `RSTERM_DISK_MOUNT=/`。

## 决策

1. **采样频率**：
   - CPU/内存/网络约每秒采样一次（本地采样节流约 900ms；SSH agent 默认 1000ms 间隔）。
   - 磁盘每 60 秒采样一次：本地 `LocalSampler` 缓存磁盘列表至 60s；SSH agent 首次及每约 60 秒发送 `d=` 磁盘 delta，其余秒通过紧凑协议保留上一快照。
2. **采集范围**：
   - 本地 Linux/Android 与 SSH agent 统一从挂载表识别真实文件系统：纳入 `/dev/*`、LVM `/dev/mapper/*`、`/dev/dm-*`、LUKS、分区、NFS/CIFS 等；排除 proc/sysfs/tmpfs/overlay/squashfs 等伪文件系统，按设备去重，根挂载优先；最多 64 个挂载点（Windows 固定盘/可移动盘也提高上限）。
   - 网络速度：本地读取 `/proc/net/dev` 汇总非 loopback 接口的累计 RX/TX，按采样间隔计算 bytes/s；SSH agent 通过 `/proc/net/dev` 发送 `n=rx_bps,tx_bps` delta。协议 `n=` 同时在 agent 解析器与状态合并中向前兼容。
3. **历史与投影**：
   - 只保留最近 60 秒历史采样（`METRICS_HISTORY_WINDOW_MS=60000`，`METRICS_HISTORY_LEN=60`），按时间窗裁剪；`MetricsSample` 增加网络上下行速率。
   - `MonitorData` 返回状态+历史；`RemoteStatusData` 增加 `net_rx_bps/net_tx_bps`。
4. **紧凑 UI**：
   - 侧边监视页只保留 CPU/内存/网络曲线卡片与磁盘区；网络卡片显示 `↓/↑` 实时速率与双折线。
   - 磁盘列表扁平展示（分隔线而非嵌套卡片），数量显示在标题右侧；侧边列表可滚动。
   - 终端底部监视栏同步显示网络速率与可横向滚动的磁盘占用（全部显示，不截断为根盘）。

## 后果

### 正面

- 网络/CPU/内存趋势实时，磁盘 I/O 开销降低一个数量级；LVM/多分区可见。
- 跨本地/SSH 使用同一 status 结构与 delta 协议；空闲协议带宽低。
- 监视界面更紧凑，底部监视栏信息完整且可滚动。

### 代价/风险

- 磁盘占用最多延迟 60 秒更新（可接受，与需求一致）。
- `/proc/net/dev` 仅 Linux/Android/SSH Linux agent 有；Windows 本地网络暂返回 None/0，UI 显示 0。
- agent 旧版本不发送 `n=` 时客户端自动缺省为 0，不破坏兼容。

### 缓解

- 协议解析对缺失/格式错误字段返回错误且不丢弃其他帧；磁盘增量标签与旧 JSON 兼容。
- 历史裁剪与窗口逻辑有单测（history_caps_at_sixty / history_keeps_only_last_minute）。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 每秒采集所有磁盘 | 需要反复 statvfs 多个挂载点，性能/日志噪声不必要 |
| 固定挂载点白名单 | 漏掉 LVM/LUKS/自定义挂载，无法满足用户环境 |
| 侧边栏保留实时 CPU/内存摘要卡片 | 与历史曲线重复，浪费窄侧边栏空间 |

## 验证

- `rsterm-remote`：`proc_net_dev_sums_non_loopback_interfaces`、`linux_mounts_include_lvm_and_skip_virtual_filesystems`、`parse_tagged_hello_and_status`（含 `n=`）、`history_keeps_only_last_minute`、`local_sample_reports_host_memory_and_disk`。
- Flutter 监视/终端状态栏编译与测试；Web codec 字段同步测试。
