# ADR-0015: tmux 持久化 Shell 集成运行时 helper

- 状态：Accepted
- 日期：2027-01-01
- 相关代码：`crates/rsterm-connection/src/shell_integration/{mod,tmux,runtime,bash,zsh,fish,posix,xonsh}.rs`、`crates/rsterm-connection/src/{local,ssh}.rs`

## 背景

旧实现把 shell 集成脚本放在每次会话随机临时文件中，并通过 tmux `default-command` 引用该路径。只要 tmux server 在应用/会话关闭后仍存活，新窗格执行旧路径时文件已被清理，提示符集成随之失效；同时 `default-command` 中嵌入较长脚本文本，容易触碰命令长度/引号边界。为了不修改用户 `.bashrc`/`.zshrc`/`config.fish`/tmux 配置，必须把 helper 放到独立的私有运行时目录并采用稳定生命周期。

## 决策

引入按用户隔离、版本化、内容 hash 命名的运行时 helper 目录：

- 根目录优先 `$XDG_RUNTIME_DIR/rsterm/shell-integration`，否则回退系统临时目录下的按 uid 隔离的私有目录；每一级要求非符号链接、属于当前用户、权限 `0700`，文件 `0600`/`0700`（脚本文件 `0700` 或由 `/bin/sh` 读取均可，采用 `0600` + `sh` 调用）。
- 布局：`<root>/v1/tmux/<shell-kind>/<key-hash>/`，`key-hash` 由集成协议版本 + shell 类型 + shell 路径计算；目录内保存该 shell 的稳定集成文件、`entry.sh`（wrapper）与 `manifest.json`（协议版本、目录、shell 与每个文件的大小/`cksum`）。写入使用同目录随机临时文件 + `create_new`/`0600` + 原子 rename；已存在文件校验为当前用户普通文件且内容匹配或安全替换。
- 所有 tmux 集成 shell（bash/zsh/fish/POSIX sh/xonsh）的 `tmux()` 函数把 `default-command` 设为短命令：若稳定 `entry.sh` 可执行/可读则运行它，否则直接回退 `<shell> -l`。`entry.sh` 在每次新窗格启动时用 POSIX `cksum` 校验各集成文件的大小与 CRC，再动态读取当前环境（`ZDOTDIR`、`ENV`、用户配置路径、HOME），使用稳定集成文件启动真实登录 shell；若任何文件缺失、不可读或被修改，wrapper 回退 `exec <shell> -l`，不阻断用户登录。
- 会话级首次启动仍可使用每会话临时启动文件（用完清除，或随会话关闭清除），但其中的 `tmux()` 指向上述稳定入口。远端 SSH 在 SFTP 可用时探测远端用户私有运行时根目录，上传稳定 helper（不随会话清理，旧版本由后续连接/版本切换清理）；探测或上传失败时回退到会话级 `default-command`，保持基本集成可用。
- 清理策略：应用/连接安装 helper 时可清理同一根目录下不属于当前版本的旧版本目录；当前版本目录不随会话关闭删除，由 `$XDG_RUNTIME_DIR` 登出清理或后续显式清理回收。不修改用户持久 shell/tmux 配置。

## 后果

### 正面

- tmux server 在应用关闭后继续运行时，新窗格仍能加载提示符集成；`default-command` 保持短路径，降低命令长度和引用失败风险。
- 文件权限/所有权/符号链接防护统一集中在运行时安装器；helper 损坏回退普通 shell。
- 用户配置与工作目录在每次窗格启动时动态读取，不固化单次会话状态。

### 代价/风险

- 会在用户运行时/临时目录留下私有的版本化小文件；需要依赖清理策略和权限校验。
- 远端需要 SFTP 上传 helper，增加连接时少量 I/O；失败时必须回退。
- 需要在真实 tmux 生命周期（detached server + 新窗格）与旧 fish 等边界上回归测试。

### 缓解

- 运行时根目录/文件创建后校验权限与所有者，拒绝符号链接；写入原子化。
- 本地用真实 tmux 测试覆盖“关闭外层会话后新建窗格仍有 OSC 133/7”；远端用脚本/单元测试覆盖上传与回退路径。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 把脚本内嵌进 `default-command` | 命令过长、引号复杂，且每次新 pane 重复解析 |
| 修改用户 rc/tmux 配置 | 违反不修改用户持久配置约定 |
| 每次会话保留 token 临时目录不清理 | 文件无限积累、临时目录生命周期不可控 |

## 验证

- 自动测试：运行时目录权限/符号链接拒绝/原子写入/旧版本清理、manifest 与 POSIX `cksum` 值、helper 文件损坏/缺失回退普通登录 shell 的实际执行、含空格与单引号路径的实际执行、真实本地 tmux detached 后新窗格集成、SSH 计划字符串与回退逻辑。
- 手工/跨平台待验证项：真实远端主机（含 nushell/Windows OpenSSH 相邻能力）与多用户/只读 `$XDG_RUNTIME_DIR` 环境。
