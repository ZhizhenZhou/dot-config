# SSH 自动密码登录（SSH_ASKPASS）

适用于**只有密码、且无法换用公钥**的服务器（典型：多人共享账号的内网机器）。
能上公钥就别用这套，见 [README.md](./README.md) 的优先级说明。

## 设计原则：白名单，不是全局开关

```
ssh <host>
   │
   ├─ 有 TTY（你在终端窗口里敲）
   │     → ssh 正常打印 "password: " 让你输入，askpass 完全不参与
   │
   └─ 无 TTY（脚本 / cron / agent 调用）
         → ssh 调 askpass 脚本
              ├─ 主机在 ~/.ssh/askpass-hosts 里 → 交付密码 ✅
              └─ 不在                          → 报错退出，不发任何密码 ✅
```

**只有登记过的服务器才走 askpass，其余一律是原版 ssh 行为。**
这是本方案与"全局 `SSH_ASKPASS_REQUIRE=force`"的根本区别，详见[失败模式](#失败模式必读)。

## 先搞清楚 TTY 是什么

TTY = 终端，指"有没有一个人类正在看着的窗口可以打字"。**它是本机 `ssh` 进程的属性，与服务器无关。**

```
iTerm2 窗口 ──(pty)──> zsh ──继承──> ssh      ✅ 有 TTY
cron / 脚本 ──(pipe)──> ssh                   ❌ 无 TTY
```

判断方法：

```bash
tty                 # /dev/ttys003 = 有；"not a tty" = 无
[ -t 0 ] && echo 有 TTY
```

`SSH_ASKPASS` 的设计场景就是"**无 TTY**"。它在有 TTY 时本来就不该被用——把这一点搞错，就会踩下面的坑。

## 三个层次：设了却没生效时按这个查

| 层 | 谁设的 | 影响范围 | 清除方式 |
|---|---|---|---|
| ① 进程继承 | 父进程环境 | 那条进程树 | 重启源头（关掉终端 / 重启 app） |
| ② shell 启动文件 | `~/.zshenv` 等 | 每个新 shell | 改文件 |
| ③ launchd 全局 | `launchctl setenv`、LaunchAgent plist | 所有 GUI app、cron，重启仍活 | `launchctl unsetenv` |

`.zshenv` 里的改动只覆盖第 ② 层。若发现"明明改过却还是旧行为"，先查是不是从旧终端继承下来的（第 ① 层）。

## 文件清单

| 文件 | 作用 | 进 git |
|---|---|---|
| `~/.zshenv` | 声明 `SSH_ASKPASS` / `DISPLAY`，**不设** `SSH_ASKPASS_REQUIRE` | 否（手工） |
| `~/.ssh/askpass-keychain.sh` | 按提示符查白名单、从安全存储取密码 | 脚本本身进，见仓库 `ssh/` |
| `~/.ssh/askpass-hosts` | 白名单：主机名 → 调哪条安全存储记录 | 否（含真实主机名） |
| `~/.ssh/config`（目标 Host） | `ControlMaster`、跳板隧道 | 否 |
| 系统安全存储 | Keychain / GNOME Keyring / DPAPI | 否 |

## 快速开始（macOS）

### 1. 存密码

```bash
security add-generic-password -a <账户> -s <名称> -w
# 例：
security add-generic-password -a <account> -s <service> -w
```

### 2. 装脚本 + 建白名单

```bash
curl -fsSL -o ~/.ssh/askpass-keychain.sh \
  https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/ssh/askpass-keychain.sh
chmod 700 ~/.ssh/askpass-keychain.sh

cat > ~/.ssh/askpass-hosts <<'EOF'
# <主机名> 或 <user>@<主机名>  <安全存储账户>:<安全存储名称>
host.example.com   <account>:<service>
EOF
chmod 600 ~/.ssh/askpass-hosts
```

### 3. 接进 shell

写入 `~/.zshenv`（**只这两项，别加 REQUIRE**）：

```sh
export SSH_ASKPASS="$HOME/.ssh/askpass-keychain.sh"
export DISPLAY="${DISPLAY:-dummy}"
# 保险：清掉从旧终端继承来的值
unset SSH_ASKPASS_REQUIRE SSH_KEYCHAIN_ACCOUNT SSH_KEYCHAIN_SERVICE
```

> **注意 `DISPLAY` 的副作用**：OpenSSH 在无 TTY 时要求 `DISPLAY` 非空才会调用 `SSH_ASKPASS`，但把 `DISPLAY=dummy` 写进全局 `.zshenv` 可能误导部分工具（如 `matplotlib`、GUI 剪贴板、`pinentry`）以为当前有 X11 图形环境。若只希望针对 `ssh` 生效，可只把 `SSH_ASKPASS` 写进 `.zshenv`，再在 `.zshrc` 用轻量包装函数局部注入 `DISPLAY`（仅交互 shell 生效）：
> ```sh
> ssh() { DISPLAY="${DISPLAY:-dummy}" command ssh "$@"; }
> ```

### 4. 验证

```bash
# 无 TTY，已登记 → 应成功
ssh -o BatchMode=no <alias> true < /dev/null

# 无 TTY，未登记 → 应看到 "未登记，拒绝提供密码"
ssh nobody@example.org true < /dev/null

# 有 TTY → 应正常弹密码框
ssh nobody@example.org
```

## 平台差异（仅安全存储与取密码命令不同）

### Linux — GNOME Keyring

```bash
secret-tool store --label="SSH <server>" account <account> service <service>

# askpass 脚本
cat > ~/.ssh/askpass-secret-tool.sh << 'EOF'
#!/bin/sh
# 与 macOS 版同理：先从 $1 解析主机名，查白名单，再取值
EOF
```

### Linux — 简单文件

```bash
printf '%s' '你的密码' > ~/.ssh/<server>-pass
chmod 600 ~/.ssh/<server>-pass
# 取密码命令（置于白名单校验之后）：cat ~/.ssh/<server>-pass
```

### Windows — DPAPI 加密文件 + PowerShell

```powershell
"你的密码" | ConvertTo-SecureString -AsPlainText -Force |
  ConvertFrom-SecureString | Out-File "$env:USERPROFILE\.ssh\<server>-pass.enc"
```

> **各平台都必须遵守同一条规则：先从 `$1` 的提示符里解析出主机名，查白名单，再交付密码。**
> 少这一步，任何新服务器都会被喂密码。macOS 版脚本可直接作为结构参考。

## SSH config 示例

```text
Host <server-alias>
    HostName <actual-hostname>
    User <username>
    ProxyJump <jump-host>
    PubkeyAuthentication no
    ControlMaster auto
    ControlPath ~/.ssh/control/%C
    ControlPersist 10m
    ServerAliveInterval 120
    ServerAliveCountMax 5
    TCPKeepAlive yes
```

> `ControlMaster` + `ControlPersist` 意味着一个 socket 生命周期内**只输一次密码**。
> 正因为省下的只是这一次输入，才不值得为它牺牲所有其它 host 的正常弹框行为。

## 日常使用

```bash
ssh <server-alias>             # 首次输密码（如有 TTY），之后复用 socket 秒连
ssh <server-alias> "command"   # agent / 脚本调用：无 TTY → 走 askpass
```

## 修改密码

```bash
# macOS
security delete-generic-password -a <account> -s <service>
security add-generic-password -a <account> -s <service> -w
# Linux (secret-tool)
secret-tool clear account <account> service <service>
secret-tool store --label="SSH <server>" account <account> service <service>
# Linux (file)
printf '%s' '新密码' > ~/.ssh/<server>-pass
```

## 失败模式（必读）

### 症状 A：某台服务器 `Permission denied (publickey,password)`，**且完全不弹密码框**

**原因**：`SSH_ASKPASS_REQUIRE=force` 被设成了全局。它让 ssh「有 TTY 也不许用」，转而去问 askpass；
而 askpass 拿的是**另一台服务器**的密码 → 必然失败，且你全程看不到任何提示。

**这是本方案早期版本的默认写法，已废弃。** 它同时造成两个后果：

1. 登不上（错误的密码）
2. **凭据泄露** —— A 服务器的密码被明文发给 B 服务器

**验证**：

```bash
echo "[$SSH_ASKPASS_REQUIRE]"     # 非空且为 force = 中招
SSH_ASKPASS_REQUIRE= ssh -o PubkeyAuthentication=no <host>   # 恢复弹框 = 确认
```

**修复**：从 `~/.zshenv` 删除该行，改为 `unset`；确认白名单方案生效。
如果某些场景确实需要「有 TTY 也自动填」，**只对单条命令临时开启**，不要写进启动文件：

```sh
alias <alias>='SSH_ASKPASS_REQUIRE=force ssh <alias>'
```

### 症状 B：改了配置却没生效

查三个层次：从旧终端继承（重启终端）→ 启动文件（`grep -rn SSH_ASKPASS ~/.zshenv ~/.zshrc`）→ `launchctl getenv SSH_ASKPASS_REQUIRE`。

### 症状 C：`askpass: <host> 未登记，拒绝提供密码`

白名单里没这台机器。要密码登录就加一行；要输密码登录就什么都不用做（有 TTY 时会弹框）。

### 症状 D：`askpass: Keychain 取不到 <account> / <service>`

```bash
security find-generic-password -a <account> -s <service> -w   # 手工确认能取到
```

取不到 → 重新存；能取到但脚本失败 → 检查 `SSH_ASKPASS_HOSTS` 是否指向了别处。

## 故障排查

```bash
# 1. 环境变量
echo "ASKPASS=[$SSH_ASKPASS] REQUIRE=[$SSH_ASKPASS_REQUIRE] DISPLAY=[$DISPLAY]"
#   REQUIRE 应当为空

# 2. 白名单可读？
ls -l ~/.ssh/askpass-hosts     # 600，且主机名与 ssh 提示符中的完全一致

# 3. 脚本可执行？
ls -l ~/.ssh/askpass-keychain.sh   # 700

# 4. 手工喂一个提示符
~/.ssh/askpass-keychain.sh "user@host.example.com's password: "

# 5. 观察 ssh 决策
ssh -v <alias> 2>&1 | grep -iE "askpass|read_passphrase|Authenticated"
```
