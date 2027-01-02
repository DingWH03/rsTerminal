# 安装、升级与卸载

> **请勿下载 `v1.3.2` / `v1.3.3`：** 这两个版本存在严重的启动问题（桌面端与 Android 进程驻留但没有窗口/界面），请使用 **`v1.3.4` 或更高版本**；旧版本仅作为历史保留。

官方产物发布在 [GitHub Releases](https://github.com/DingWH03/rsterm/releases)，通常包含 `SHA256SUMS`。签名状态（GPG/Windows Authenticode 可能未配置、Android release 强制签名）见 [发布流程与签名](../../release-process.md)。

## Linux x64

### AppImage（便携推荐）

```bash
chmod +x rsTerminal_<版本>_linux-x86_64.AppImage
./rsTerminal_<版本>_linux-x86_64.AppImage
# 若系统无 FUSE，可解包运行：
./rsTerminal_<版本>_linux-x86_64.AppImage --appimage-extract-and-run
```

### 便携 tar.gz

```bash
tar -xzf rsTerminal_<版本>_linux-x64.tar.gz
cd rsTerminal
./rsterm
# 独立编辑器：./rsTerminal-editor
```

### Debian/Ubuntu

```bash
sudo apt install ./rsTerminal_<版本>-1_amd64.deb
```

安装到 `/usr/bin/rsTerminal`、`/usr/lib/rsTerminal/`，文档与许可证在 `/usr/share/doc/rsterm/`。

### Arch Linux

```bash
sudo pacman -U rsterm-<版本>-1-x86_64.pkg.tar.zst
```

许可证/声明位于 `/usr/share/licenses/rsterm/`。

### Fedora/openSUSE/RHEL

```bash
sudo dnf install ./rsterm-<版本>-1.x86_64.rpm
# openSUSE: sudo zypper install ./rsterm-<版本>-1.x86_64.rpm
```

### 运行依赖与串口/蓝牙

- 需要 GTK 3、GLib、EGL/GLES、ALSA、udev、xkbcommon 等桌面库。
- Linux 串口通常要求用户属于 `dialout` 或 `uucp` 组（或配置 udev 规则）。
- BLE 依赖 BlueZ/DBus 及用户权限；桌面行为随发行版/硬件而异。
- 本地终端使用 `$SHELL` 或系统默认 shell。

### 卸载

删除 AppImage/tar 目录；deb 用 `sudo apt remove rsterm`；Arch 用 `sudo pacman -R rsterm`；RPM 用 `sudo dnf remove rsterm` 或 `sudo zypper remove rsterm`。用户配置需按 [数据与备份](data-and-backup.md) 手动清理。

## Windows x64

- `rsTerminal_<版本>_windows-x64-setup.exe`：Inno Setup 安装器。
- `rsTerminal_<版本>_windows-x64-portable.zip`：解压运行 `rsterm.exe`。
- `rsTerminal_<版本>_windows-x64-portable.exe`：单文件 7-Zip SFX 便携版。

当前 Windows 产物**未签名**，SmartScreen 可能提示；请核对 `SHA256SUMS`。独立编辑器在 Windows 上由主程序启动（使用继承的 stdio 管道），当前安装包不再提供单独的“RsTerminal Editor”开始菜单快捷方式。升级运行新安装包或替换便携文件即可，配置保留在 `%APPDATA%\rsTerminal\rsTerminal\config`。卸载可通过系统设置或删除便携目录；配置目录需手动删除。

## Android

Release 按 ABI 拆分：

- `app-arm64-v8a-release.apk`（主流 ARM64 设备）
- `app-armeabi-v7a-release.apk`（旧 32 位 ARM）
- `app-x86_64-release.apk`（x86_64 模拟器等）

通过浏览器/文件管理器侧载或 `adb install -r app-arm64-v8a-release.apk`。本项目不经 Google Play 分发。Release APK 由 CI Secrets 中的私有签名密钥签名；PR/开发 CI 的 `*-debug.apk` 仅供测试，不能替代正式版。

- 升级：`v1.3.0` 起 Android 发布使用新的签名密钥，旧 `1.2.x` 版本没有直接覆盖升级路径；请先备份所需数据、卸载旧版后再安装新 APK（卸载会删除应用私有数据）。之后由同一签名密钥签发的 `1.3.x` 版本可直接覆盖安装。
- 卸载：系统设置/应用信息卸载会删除应用私有数据（连接、密钥、日志等）。
- 权限：见 [权限与隐私](permissions.md)，应用内“设置 → 权限管理”可查看状态与影响。

## Web 服务（`rsterm-server`）

产物：`rsTerminal-web_<版本>_linux-x64.tar.gz` 与 `rsTerminal-web-server_<版本>_linux-x86_64.AppImage`。

```bash
./rsterm-server --bind 127.0.0.1:7337
# 浏览器打开 http://127.0.0.1:7337/
```

非回环绑定必须提供 `--token` 或 `RSTERM_WEB_TOKEN`：

```bash
./rsterm-server --bind 0.0.0.0:7337 --token "$(openssl rand -hex 24)"
# 打开 http://主机:7337/?token=<token>，随后换取 HttpOnly Cookie
```

HTTPS 反向代理、`--secure-cookie`/`RSTERM_WEB_SECURE_COOKIE=1`、systemd、容器与域名白名单见 [Web 部署与安全](../../web-deployment.md)。服务端配置目录为运行用户下的 `rsterminal-server`（与桌面版 `rsterminal` 分离，可同时运行；由 `XDG_CONFIG_HOME`/HOME 决定），建议为 systemd/容器显式设置 `XDG_CONFIG_HOME`。升级时停止服务、替换程序并保留配置目录；卸载删除程序并可选删除配置目录。

## 从源码构建

见 [CONTRIBUTING.md](../../../CONTRIBUTING.md) 与 [development.md](../../development.md)。Rust 工具链使用滚动最新 stable（不固定版本）；CI 使用 Flutter 3.50.3。Android release 构建缺少签名配置会直接失败，配置方法见 [release-process.md](../../release-process.md)。
