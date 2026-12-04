# 服务器 SSH 加固：公钥 → 关密码 → 普通用户 + sudo

适用：自己独占的公网 Linux 机器（VPS / 云主机）。
目标是把 SSH 的入口从「猜密码」收窄成「持有私钥」。

## 目标状态

| 项目 | 目标值 | 效果 |
|---|---|---|
| `PasswordAuthentication` | `no` | 密码这条路彻底关闭 |
| `PermitRootLogin` | `no` | root 不能直接 SSH |
| 日常登录用户 | 普通用户 + 密钥 | 最小权限 |
| 提权 | `sudo`，**需要密码** | 拿到私钥也拿不到 root |

三层门：**私钥 → 用户密码 → 控制台 VNC**。

> 顺序很重要：**先验证新入口能用，再关旧入口。**
> 每一步都留后路，绝不在没有验证的情况下关掉自己正在用的通道。

## 前置：确认后路

动手前必须确认有**不依赖 SSH 密码**的救援通道：

| 平台 | 后路 |
|---|---|
| 阿里云 ECS | 控制台 → 实例 → 远程连接 → VNC / Workbench |
| 阿里云轻量 | 控制台 → 远程连接 |
| AWS | EC2 Instance Connect / Session Manager |
| 通用 VPS | 服务商的 VNC 控制台 |

**没有后路就不要做第 3 步之后的任何操作。**

## 步骤

### 0. 记录现状

```bash
ssh root@<host> 'grep -nE "^(Port|PermitRootLogin|PasswordAuthentication)" /etc/ssh/sshd_config'
ssh root@<host> 'sshd -T | grep -iE "^(port|permitrootlogin|passwordauthentication|pubkeyauthentication) "'
```

`sshd -T` 是**权威**——它输出最终生效值。判断配置是否生效永远以它为准，不要只看 `grep`。

### 1. 本机生成密钥

```bash
ssh-keygen -t ed25519 -C "<machine-name>-<year>"
```

注释要能辨认是哪台机器，否则多台之后分不清。

### 2. 装公钥并**验证**

```bash
ssh-copy-id -i ~/.ssh/id_ed25519.pub root@<host>

# 关键：强制排除密码兜底，证明真的是密钥进去的
ssh -o PasswordAuthentication=no -o IdentitiesOnly=yes root@<host> 'whoami'
```

不加 `-o PasswordAuthentication=no` 的话，可能是密码登进去的，你会以为密钥已经可用。

验证失败通常是权限问题：

```bash
stat -c '%a %U:%G %n' ~ ~/.ssh ~/.ssh/authorized_keys
# 期望 700 / 700 / 600
```

### 3. 关闭密码登录

Debian 12+ / Ubuntu 22.04+ 默认在 `/etc/ssh/sshd_config` 顶部有 `Include /etc/ssh/sshd_config.d/*.conf`，云镜像常在 `50-cloud-init.conf` 里开启密码登录。因为 OpenSSH 按**第一个**读到的值生效，优先用 `00-` 前缀 drop-in 压住它，还能避免 `apt` 升级覆写主配置：

```bash
# 先看主配置是否启用了 drop-in，以及现有配置位置
grep -n '^Include' /etc/ssh/sshd_config
grep -rnE '^\s*(PasswordAuthentication|PermitRootLogin)\b' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/ 2>/dev/null

# 方式 A：主配置顶部有 Include /etc/ssh/sshd_config.d/*.conf（推荐）
printf '%s\n' 'PasswordAuthentication no' | tee /etc/ssh/sshd_config.d/00-hardening.conf

# 方式 B：没有 Include 时直接改主配置（先备份）
# cp -a /etc/ssh/sshd_config /etc/ssh/sshd_config.bak.$(date +%Y%m%d-%H%M%S)
# sed -i -E 's|^#?PasswordAuthentication[[:space:]]+.*|PasswordAuthentication no|' /etc/ssh/sshd_config

sshd -t                                        # 语法校验，失败就别往下走
sshd -T | grep -i '^passwordauthentication '   # 必须输出 no
systemctl reload ssh
```

`reload` 不断开已有连接，`restart` 会。**永远先 reload。**

### 4. 建普通用户（或复用镜像自带的）

很多云镜像已经建好了普通用户（阿里云 Debian 是 `admin`，Ubuntu 是 `ubuntu`），并配好 `NOPASSWD` sudo。先看有没有：

```bash
awk -F: '$3>=1000 && $3<65534 {print $1" uid="$3" shell="$7}' /etc/passwd
grep -rE '^[a-z]+ ALL=\(ALL\)' /etc/sudoers /etc/sudoers.d/ 2>/dev/null
```

没有就建：

```bash
adduser --disabled-password --gecos "" <user>
usermod -aG sudo <user>
install -d -m 700 -o <user> -g <user> /home/<user>/.ssh
cp /root/.ssh/authorized_keys /home/<user>/.ssh/authorized_keys
chown <user>:<user> /home/<user>/.ssh/authorized_keys
chmod 600 /home/<user>/.ssh/authorized_keys
```

### 5. 关闭 root 登录

**必须在第 4 步验证通过之后。**

```bash
ssh <user>@<host> 'whoami; sudo -n whoami'     # 两个都要对
```

确认后：

```bash
# 方式 A：对应上一步的 drop-in 文件（推荐）
printf '%s\n' 'PermitRootLogin no' | tee -a /etc/ssh/sshd_config.d/00-hardening.conf

# 方式 B：直接改主配置（覆盖 yes 或 prohibit-password）
# cp -a /etc/ssh/sshd_config /etc/ssh/sshd_config.bak.$(date +%Y%m%d-%H%M%S)
# sed -i -E 's|^#?PermitRootLogin[[:space:]]+.*|PermitRootLogin no|' /etc/ssh/sshd_config

sshd -t && sshd -T | grep -i '^permitrootlogin '   # 必须 no
systemctl reload ssh
```

### 6. 让 sudo 需要密码

云镜像默认常是 `NOPASSWD:ALL`（常见于 `/etc/sudoers.d/90-cloud-init-users` 或 `/etc/sudoers`），意味着**拿到私钥就等于拿到 root**。改掉它。
注意：`sudoers` 按**最后一条匹配规则**生效，所以必须找出所有包含 `NOPASSWD` 的文件一并处理。

先确认没有自动化依赖免密 sudo，并定位规则所在文件：

```bash
crontab -l; sudo crontab -l
ls /etc/cron.d/ /etc/cron.daily/
systemctl list-timers --all
command -v docker && docker ps
grep -rl 'sudo' /home/<user> /opt /usr/local/bin 2>/dev/null
sudo grep -rn 'NOPASSWD' /etc/sudoers /etc/sudoers.d/
```

**顺序不能反：先设密码，再改 sudoers。**

```bash
# ① 设密码
sudo passwd <user>
sudo passwd -S <user>          # 期望第二列是 P（原来可能是 L）

# ② 确认 sudo 仍可用
sudo -n whoami

# ③ 在临时副本上改（TARGET 取自上面的 grep 结果，如 /etc/sudoers.d/90-cloud-init-users）
TARGET=/etc/sudoers.d/90-cloud-init-users
TS=$(date +%Y%m%d-%H%M%S)
sudo cp -a "$TARGET" "${TARGET}.bak.$TS"
sudo cp "$TARGET" /tmp/sudoers.new
sudo sed -i -E 's|^([[:space:]]*<user>[[:space:]]+ALL=\(ALL(:ALL)?\)[[:space:]]+)NOPASSWD:[[:space:]]*ALL|\1ALL|' /tmp/sudoers.new
sudo chmod 440 /tmp/sudoers.new
sudo visudo -c -f /tmp/sudoers.new          # 不通过就停在这里，生产文件未动

# ④ 替换（@includedir 会跳过含 . 或 ~ 结尾的文件；移到 /root/ 防止日后手动改名误生效）
sudo install -o root -g root -m 440 /tmp/sudoers.new "$TARGET"
sudo mv "${TARGET}.bak.$TS" /root/
sudo rm -f /tmp/sudoers.new
sudo visudo -c

# ⑤ 清缓存后测试
sudo -k && sudo whoami                      # 应该提示 [sudo] password for <user>:
```

> 不要在 `/etc/sudoers` 上直接 `sed -i`。写错一个字符，sudo 拒绝加载任何规则，连修都需要 root。
> 「临时文件 → `visudo -c -f` → `install` 替换」让生产文件永远不会处于语法错误状态。

## 验证清单

```bash
# 入口
ssh <user>@<host> 'whoami'                                  # ✅ 普通用户
ssh root@<host>                                             # ❌ Permission denied
ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password <user>@<host>
                                                            # ❌ Permission denied (publickey).

# 服务器声明
sshd -T | grep -iE '^(port|permitrootlogin|passwordauthentication|pubkeyauthentication) '
# passwordauthentication no / permitrootlogin no / pubkeyauthentication yes

# 提权
sudo -k && sudo whoami                                      # ✅ 提示密码

# 日志确认没有密码尝试
journalctl -u ssh | grep -c 'Failed password'               # 应停止增长
```

## 常见坑

| 现象 | 原因 | 处理 |
|---|---|---|
| `passwd: Authentication token manipulation error` | 账户密码字段是 `!`（锁定），改自己密码要先验证旧密码，锁定的账户无法验证 | `sudo passwd <user>`（root 改不需要验证旧密码）|
| 切到普通用户后 `sed -i` 报 `Permission denied` | 忘了 `sudo` | 全部加 `sudo` |
| 改了 sudoers 后 sudo 直接不可用 | 先改了 sudoers 才设密码，账户仍锁定 | 用 `passwd` 自助设密码（不需要 sudo）；或走控制台 |
| `sudo -n` 一直失败，以为坏了 | sudo 有 15 分钟凭据缓存 | `sudo -k` 再测 |
| drop-in 写了不生效 | `sshd_config` 顶部 `Include`，**第一个**获得的值生效，`50-*` 会压掉 `99-*` | 用 `00-` 前缀，或直接改主配置；判断以 `sshd -T` 为准 |
| 改了配置没反应 | 忘了 `systemctl reload` | reload 不影响已有连接 |
| Debian 上 `systemctl restart sshd` 说找不到 | Debian/Ubuntu 服务名是 `ssh`，`sshd` 只是别名 | `systemctl reload ssh` |
| 关掉 root 后，控制台「远程连接」进不去 | 控制台用 root 登录，而 root 被禁 | 排查前先确认控制台用的哪个用户；保留它依赖的 key |
| 升级时弹 `Should kexec-tools handle reboots?` | 内核升级拉入 `kexec-tools` | 选 **No**：云主机上跳过固件初始化收益为零 |
| 升级后密码登录/root 登录自己又开了 | `/etc/ssh/sshd_config` 或 `/etc/sudoers` 被 dpkg 换成了维护者版本 | 包里提示 conffile 时选 **keep current version**；事后用 `sshd -T` / `sudo -k && sudo whoami` 复查 |
| `'xterm-ghostty': unknown terminal type` | 服务器的 terminfo 库里没有本机终端的定义 | 把定义传过去并编译到用户目录（无需 sudo）：<br>`infocmp -x $TERM > /tmp/t.src`（本机）<br>`scp /tmp/t.src <host>:/tmp/`<br>`ssh <host> 'tic -x -o ~/.terminfo /tmp/t.src'` |
| 自动更新“看着没装东西” | 只匹配 `codename=当前代号`，`-updates` / `-backports` 被 -32768 pin 掉了 | 这是 Debian 默认行为；用 `sudo unattended-upgrade --dry-run --debug` 确认排除动作 |
| 以为系统还是 stable，其实已是 oldstable | 新稳定版发布后旧代号自动转 oldstable | 看 `/var/lib/apt/lists/*Release` 的 `Suite:` 和 `Date:`；`Date` 还在更新就说明安全补丁仍在流入 |

## 加新机器

每台机器**各自生成密钥**，只把 `.pub` 注册进去。不要复制私钥——复制后无法单独撤销，且任一台泄露全线沦陷。

```bash
# 新机器
ssh-keygen -t ed25519 -C "laptop-<year>"

# 从已有密钥的机器推送（关掉密码登录后 ssh-copy-id 依然可用：
# 它是「用现有 key 登录 + 追加新 key」，不需要密码）
ssh <user>@<host> 'cat >> ~/.ssh/authorized_keys' < 新机器.pub

# 立刻验证
# (在新机器上) ssh -o PasswordAuthentication=no <user>@<host> 'echo ok'
```

管理：

```bash
# 列出所有 key（指纹 + 注释 + 行号）
ssh <user>@<host> 'ssh-keygen -lf ~/.ssh/authorized_keys'

# 撤销某台（私钥丢失时立刻做，无需 reload）
ssh <user>@<host> 'sed -i "/<注释>/d" ~/.ssh/authorized_keys'
```

## 撤销与回滚

```bash
# 恢复密码登录 / root 登录（在机器上，或走控制台）
sudo rm -f /etc/ssh/sshd_config.d/00-hardening.conf
# 若用的是方式 B（改主配置）：
# sudo cp /etc/ssh/sshd_config.bak.<时间戳> /etc/ssh/sshd_config
sudo sshd -t && sudo systemctl reload ssh

# 恢复免密 sudo（$TARGET 为原 sudoers 文件路径）
sudo install -o root -g root -m 440 /root/<文件名>.bak.<时间戳> "$TARGET" && sudo visudo -c
```

## 打补丁：先清积压，再开自动更新

SSH 加固只挡「猜密码」。挡不住软件本身的已知漏洞。
一台很久没更新的机器，166 个公开 CVE 摆在那里，比任何 SSH 配置的风险都大。

顺序是：**先手工清一次积压，再交给自动更新**。积压太多时让自动更新慢慢磨，
中间那几天仍然暴露。

### 1. 先看积压多少

```bash
apt-get -s upgrade | grep -c '^Inst'
apt-get -s upgrade | grep -ci security
```

### 2. 手工全量升级

```bash
sudo apt update
sudo apt full-upgrade -y
```

两个交互提示要小心：

| 提示 | 选 | 原因 |
|---|---|---|
| `Should kexec-tools handle reboots?` | **No** | 云主机上跳过固件初始化的收益为零，出问题时反而看不到引导过程 |
| `Configuration file '/etc/ssh/sshd_config' ...` | **keep the current version** | 否则 `PasswordAuthentication no` / `PermitRootLogin no` 被打回默认 |
| `Configuration file '/etc/sudoers' ...` | **keep the current version** | 否则 `NOPASSWD:ALL` 复活 |
| `Restart services during package upgrades without asking?` | Yes | 省得逐个确认 |

> 就算全按错了也不会锁死：`authorized_keys` 不受影响，密钥照样能登录，只是安全配置被打回，重做一次。

内核升级后必须重启：

```bash
cat /var/run/reboot-required      # "*** System restart required ***"
sudo reboot
```

### 3. 装 unattended-upgrades

```bash
sudo apt install -y unattended-upgrades
sudo dpkg-reconfigure --priority=low unattended-upgrades   # 选 Yes
```

非交互写法（等价）：

```bash
printf '%s\n' \
  'APT::Periodic::Update-Package-Lists "1";' \
  'APT::Periodic::Unattended-Upgrade "1";' \
  | sudo tee /etc/apt/apt.conf.d/20auto-upgrades
sudo systemctl enable --now unattended-upgrades
```

### 4. 验证

```bash
cat /etc/apt/apt.conf.d/20auto-upgrades        # 两行都应为 "1"
systemctl is-enabled unattended-upgrades       # enabled
systemctl is-active unattended-upgrades        # active
systemctl list-timers apt-daily-upgrade.timer --no-pager

# 看实际启用的升级源（去掉注释）
grep -vE '^\s*//|^\s*$' /etc/apt/apt.conf.d/50unattended-upgrades | head -30

# 干跑：看它会动哪些包，以及哪些源被排除
sudo unattended-upgrade --dry-run --debug 2>&1 | tail -25
```

### 5. 怎么读 Origins-Pattern

Debian 12 默认只启用三行：

```
"origin=Debian,codename=${distro_codename},label=Debian";
"origin=Debian,codename=${distro_codename},label=Debian-Security";
"origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
```

第一行看起来像「全量升级」，其实不是：它要求 **codename 必须等于当前代号**（如 `bookworm`），
所以只匹配基础套件，不会跑到 `-updates` / `-backports` / testing。

| 源 | codename | 是否被自动升级 |
|---|---|---|
| `bookworm` | `bookworm` | ✅（第一行）|
| `bookworm-security` | `bookworm-security` | ✅（第二、三行）|
| `bookworm-updates` | `bookworm-updates` | ❌ |
| `bookworm-backports` | `bookworm-backports` | ❌ |

干跑里能直接看到排除动作：

```
Marking not allowed ... bookworm-updates    with -32768 pin
Marking not allowed ... bookworm-backports  with -32768 pin
Packages blacklist due to conffile prompts: []     ← 你改过的 conffile 不会导致包被跳过
```

### 6. 默认不做的事

| 项 | 默认值 | 含义 |
|---|---|---|
| `Automatic-Reboot` | 注释（即 `false`）| 内核更新后**不会自己重启**，只是出现 `/var/run/reboot-required` |
| `Mail` | 注释 | 不发邮件 |
| `Remove-Unused-Dependencies` | 注释（`false`）| 不自动删依赖 |
| `Remove-Unused-Kernel-Packages` | `true` | **会**自动删旧内核 |

想让它自动重启（裸机不建议）：

```
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
```

### 7. 判断系统是不是已经 oldstable

自动更新照跑，但要知道自己在哪个支持阶段。看 Release 文件的 `Suite`：

```bash
for f in /var/lib/apt/lists/*Release; do
  grep -H -E '^(Suite|Date):' "$f" 2>/dev/null
done | grep -E 'Suite: (old)?stable'
```

```
Suite: oldstable-security    Date: ...   ← 新稳定版已发布，当前在 oldstable + LTS
Suite: stable-security       Date: ...   ← 当前正式稳定版
```

判断依据是 **`Date` 是否还在更新**，不是版本号。`Date` 是今天，就说明安全补丁还在流入。

> 因为用的是 `codename=${distro_codename}`，将来 `do-release-upgrade` 升到新代号时，
> 这套配置会自动跟着换，不需要改。

### 8. 让普通用户能读日志

`/var/log/unattended-upgrades/` 是 `root:adm 750`，普通用户读不到。加进 `adm` 组即可（只有读权限，无提权）：

```bash
sudo usermod -aG adm <user>     # 重新登录后生效
tail /var/log/unattended-upgrades/unattended-upgrades.log
```

## 这套做完还有没有事可做

| 项 | 价值 | 说明 |
|---|---|---|
| **打补丁 + 自动安全更新** | **最高** | 见上一节。防的是软件本身的 CVE，不是登录手法 |
| 管理员密码存密码管理器 | 高 | 它只用于 `sudo`，最容易被忘 |
| 防火墙限源 IP | 中 | 有固定公网 IP 时最有用 |
| `fail2ban` | 低 | 密码已关，无密可爆；主要作用是减少日志噪声 |
| 改 SSH 端口 | 很低 | 只避开无差别扫描，不防有目标的攻击；要同步改防火墙和客户端配置 |
| 备份私钥 | 低 | 有控制台后路时不必要；多一份拷贝反而多一个泄露面 |

## 记录

| 项目 | 目标 |
|---|---|
| SSH 端口 | 22 |
| 密码登录 | 关闭 |
| root 登录 | 关闭 |
| 日常用户 | 普通用户 + 密钥 |
| sudo | 需要密码 |
| 补丁 | 积压清零，每日自动装安全更新 |
| 旧内核 | 自动清理 |
| 后路 | 控制台 VNC / Workbench |
