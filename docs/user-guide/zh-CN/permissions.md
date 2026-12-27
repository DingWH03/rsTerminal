# 权限与隐私

RsTerminal 只在使用相关功能时申请所需权限，没有遥测、分析、广告或账号系统。网络行为与数据处理见 [PRIVACY.md](../../../PRIVACY.md)。

## Android 权限

在应用内“设置 → 权限管理”（仅 Android）可查看授权状态、用途与未授权影响，点击条目申请权限或跳转相关系统设置；也可随时在 Android 系统设置 → 应用 → RsTerminal 中管理。

| 权限项 | 用途 | 未授权/未允许时 |
|--------|------|------------------|
| **通知**（Android 13+ `POST_NOTIFICATIONS`） | 命令完成提醒与后台会话常驻通知 | 不显示通知；终端会话仍可运行 |
| **后台运行**（忽略电池优化） | 切到后台后保持终端会话与网络连接 | 系统可能暂停或断开网络会话 |
| **完全存储权限**（Android 11+ `MANAGE_EXTERNAL_STORAGE`；旧版读写存储） | 文件管理器浏览/管理共享存储 | 只能访问应用私有存储，无法浏览共享存储 |
| **蓝牙**（Android 12+ `BLUETOOTH_SCAN`/`CONNECT`；Android 11 及以下旧蓝牙 + 位置） | 扫描和连接 BLE UART 设备 | 无法使用 BLE 会话，其他连接类型不受影响 |

清单中的其他权限不弹运行时授权框：

- `INTERNET`：SSH/SFTP/Web/更新检查等网络功能。
- `FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_SPECIAL_USE`、`WAKE_LOCK`：后台会话/前台通知保活。
- `ACCESS_FINE_LOCATION`（maxSdkVersion 30）：Android 11 及以下 BLE 扫描所需；Android 12+ 的 `BLUETOOTH_SCAN` 标记 `neverForLocation`。
- 旧版 Android 的读写存储权限（受版本限制）。

应用**不会**申请通讯录、相机、麦克风、短信、通话记录或分析统计权限；BLE 只连接你选择的设备，不上传扫描结果。

## 桌面权限边界

- **文件**：文件管理器/编辑器以当前用户权限访问文件，无提权助手。
- **终端**：本地终端以当前用户与环境启动 shell。
- **网络**：只连接你配置的 SSH/SFTP/转发主机；启用更新检查时只访问 GitHub。
- **串口**：Linux 通常需要加入 `dialout`/`uucp` 组或 udev 规则；Windows 使用 COM 口。
- **BLE**：依赖系统蓝牙栈（Linux BlueZ/DBus、Windows 蓝牙、Android 权限）。
- **外部链接/打开文件**：仅由用户操作触发；终端 OSC 链接打开前会警告确认。Android 仅允许 `http`/`https`/`mailto` 链接并通过系统浏览器 Intent 打开；Web 界面在浏览器新标签页/窗口打开，不在服务端启动程序。

## macOS / iOS

非官方支持平台，无权限/隐私承诺，见 [SUPPORT.md](../../../SUPPORT.md)。

## Web 服务（`rsterm-server`）

服务以部署用户/容器权限运行；能访问 HTTP 端点的人即可控制会话。非回环绑定必须使用 `--token`/`RSTERM_WEB_TOKEN`，并通过 HTTPS 反向代理与网络访问控制保护，绝不裸露未认证服务。部署说明见 [Web 部署与安全](../../web-deployment.md)。
