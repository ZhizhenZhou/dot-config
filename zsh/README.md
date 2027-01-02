# zsh

## 安装

用平台包管理器装 `zsh`、`curl`、`git`。

再把 zsh 设为默认 shell：

```bash
chsh -s "$(which zsh)"
```

装 oh-my-zsh：

```bash
sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)"
```

## 应用本仓库配置

```bash
sh -c "$(curl -fsSL https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/zsh/install.sh)"
```

（若已临时 clone 本仓库，也可直接执行 `sh zsh/install.sh`，脚本会以独立副本安装主题，删掉克隆目录不受影响。）

## 可选

### 隐藏 prompt 中的用户名

主题默认显示 `用户名@主机名`，以下方式隐藏：

```bash
echo "export PROMPT_HIDE_USER=1" >> ~/.zshenv
```

### 终端代理

把 [proxy.sh](./proxy.sh) 放到任意位置（推荐 `~/.oh-my-zsh/custom/`），
在 `~/.zshenv` 设置候选端口（本机值，不要提交进仓库），并在 `~/.zshrc` 末尾加载（路径按实际位置替换）：

```bash
# ~/.zshenv
export PROXY_PORTS="<端口1> <端口2>"   # 只有一个端口就写一个
```

```bash
# ~/.zshrc 末尾
[ -f <路径>/proxy.sh ] && source <路径>/proxy.sh
```

#### 自动检测规则

启动时按以下优先级决定是否导出代理环境变量：

1. **已有代理环境变量**（`HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY` 及小写）→ 原样保留，不覆盖。
2. **显式配置**（`PROXY_URL` / `PROXY_SOCKS_URL` 优先级高于 `PROXY_HOST`）：
   - `PROXY_URL`：只接受 `http://` / `https://`，写入 `http_proxy` / `https_proxy`；
   - `PROXY_SOCKS_URL`：只接受 `socks5://` / `socks5h://`，写入 `all_proxy` / `ALL_PROXY`；
   - `PROXY_HOST`：`host` 或 `host:port`；不带端口时取 `PROXY_PORTS` 第一个有效端口；按 mixed 端点写入 HTTP(S) 和 `all_proxy`；
   - 非法或不完整的配置会被忽略。
3. **本机代理检测**：
   - macOS：先读 `scutil --proxy`（只接受指向 `127.0.0.1` / `localhost` 的 loopback 配置；`localhost` 规范化为 `127.0.0.1`；HTTP / HTTPS / SOCKS 分别映射；无 SOCKS 时 `all_proxy` 留空）；
   - 否则读内核监听表（**不建立 TCP 连接**）：
     - Linux / WSL：单次扫描 `/proc/net/tcp` 与 `/proc/net/tcp6` 的 `LISTEN` 状态，再按 `PROXY_PORTS` 顺序匹配；
     - macOS / 其他 Unix：`lsof -nP -i4TCP -sTCP:LISTEN -Fn`（只解析 `n*` 行）；
   - `PROXY_PORTS` 为空时跳过监听表检测（macOS 仍可仅靠 `scutil` 命中）。
4. **都没命中** → 保持直连，或交给 TUN / 容器环境接管。

自动检测不会调用 `nc`、也不会建立连接；`nc` 只在手动执行 `proxy on` 时做存活校验/监听表兜底（先查监听表，查不到才探），并带超时和 `-n`（macOS `nc -zn -G 1`，Linux `nc -zn -w 1`）。

#### 为什么这样检测 / 性能说明

早期做法是在 `.zshrc` 启动时同步执行 `nc -z` 探测本地端口；如果代理客户端（如 FlClash）的 accept 队列暂时堵塞，`nc` 会卡住数秒，拖慢 shell 和 dsh 等依赖登录 shell 环境的应用启动。

现在自动检测改为被动查询：macOS 读 `scutil --proxy`（毫秒级），Linux/WSL 读 `/proc/net/tcp*`，macOS 兜底用 `lsof` 查监听表；自动路径不建立 TCP 连接，也不会调用 `nc`。`nc` 只保留为手动 `proxy on` 的存活校验/兜底，并带 `-n` 和 1 秒超时。检测也不读任何特定代理软件的配置文件，保持与客户端无关。

`NO_PROXY` / `no_proxy` 统一设为 `127.0.0.1,localhost,::1`。

`PROXY_PORTS` / `PROXY_HOST` 按 **mixed 端口**处理（同一端口同时接受 HTTP CONNECT 与 SOCKS5）。如果客户端把 HTTP 和 SOCKS 分开监听，请显式使用 `PROXY_URL` + `PROXY_SOCKS_URL`；macOS `scutil` 的分协议映射在自动启动和手动 `proxy on`（校验存活后）中都会保留。

#### 可用命令

- `proxy on`：跳过“已有 env”规则，重新按显式配置 → macOS `scutil`（校验端口存活，丢弃死端口映射）→ 本机监听表（有界 `nc` 兜底）检测并启用代理
- `proxy on <端口>`：跳过自动检测，直接把当前 shell 指向 `127.0.0.1:<端口>`
- `proxy off`：清除当前 shell 的代理变量（不持久化到其它 shell）
- `proxy status`：显示当前状态、命中来源（`external` / `explicit` / `scutil` / `proc` / `lsof` / `nc` / `manual` / `none`）以及各候选端口是否在监听

新开终端时自动按上述规则检测；全部未命中则保持关闭。

#### WSL / TUN 说明

- **已有环境变量优先**：WSL Win11 `autoProxy`、systemd、容器、SSH 注入的代理变量不会被覆盖。
- **TUN 模式**：通常不需要代理环境变量；没有 env 且本机监听表没有对应端口时，脚本不会做任何事。
- **WSL NAT + Windows 宿主代理**：Linux `/proc` 看不到 Windows 侧监听端口，可：
  - 用 `PROXY_HOST` / `PROXY_URL` 显式指定宿主可达地址；
  - 把代理客户端装在 WSL 内；
  - Win11 使用 mirrored 网络模式配合 `autoProxy`。

#### 已知边界

- macOS 非 root 的 `lsof` 看不到 root 进程监听的端口；自动路径不会用 `sudo`，也不会回退到无超时 `nc`。需要时手动执行 `proxy on` 可触发有界 `nc` 兜底。
- 自动路径信任 macOS 系统代理设置（`scutil --proxy`）；如果代理 App 异常退出但系统代理配置残留，自动初始化可能导出指向死端口的变量（此时系统其它 App 通常也受影响）。手动 `proxy on` 会校验 `scutil` 给出的每个协议端口（同端口只探一次，监听表查不到时用有界 `nc` 兜底），丢弃死端口映射，再回退到 `PROXY_PORTS` 查找存活端口。
- 第一版只自动识别 IPv4 loopback/wildcard、IPv6 wildcard `::`（要求 `bindv6only=0`）和 IPv4-mapped `::ffff:127.0.0.1`；纯 `::1` 监听会被忽略，`scutil` 也只接受 IPv4 loopback / `localhost`。
- 依赖：`zsh` / `bash` 或 POSIX sh；macOS 自带 `scutil` / `lsof` / `nc`；Linux 使用 `/proc/net/tcp*`，缺失时再用 `lsof` 或手动 `proxy on` 的 `nc` 兜底。
