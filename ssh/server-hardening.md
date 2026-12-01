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

```bash
cp -a /etc/ssh/sshd_config /etc/ssh/sshd_config.bak.$(date +%Y%m%d-%H%M%S)

sed -i 's|^PasswordAuthentication yes$|PasswordAuthentication no|' /etc/ssh/sshd_config

sshd -t                                    # 语法校验，失败就别往下走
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
cp -a /etc/ssh/sshd_config /etc/ssh/sshd_config.bak.$(date +%Y%m%d-%H%M%S)
sed -i 's|^PermitRootLogin prohibit-password$|PermitRootLogin no|' /etc/ssh/sshd_config
sshd -t && sshd -T | grep -i '^permitrootlogin '   # 必须 no
systemctl reload ssh
```

### 6. 让 sudo 需要密码

云镜像默认常是 `NOPASSWD:ALL`，意味着**拿到私钥就等于拿到 root**。改掉它。

先确认没有自动化依赖免密 sudo：

```bash
crontab -l; sudo crontab -l
ls /etc/cron.d/ /etc/cron.daily/
systemctl list-timers --all
command -v docker && docker ps
grep -rl 'sudo' /home/<user> /opt /usr/local/bin 2>/dev/null
```

**顺序不能反：先设密码，再改 sudoers。**

```bash
# ① 设密码
sudo passwd <user>
sudo passwd -S <user>          # 期望第二列是 P（原来可能是 L）

# ② 确认 sudo 仍可用
sudo -n whoami

# ③ 在临时副本上改，校验通过才替换
TS=$(date +%Y%m%d-%H%M%S)
sudo cp -a /etc/sudoers /etc/sudoers.bak.$TS
sudo cp /etc/sudoers /tmp/sudoers.new
sudo sed -i 's|^<user>[[:space:]]*ALL=(ALL)[[:space:]]*NOPASSWD:ALL|<user> ALL=(ALL) ALL|' /tmp/sudoers.new
sudo chmod 440 /tmp/sudoers.new
sudo visudo -c -f /tmp/sudoers.new          # 不通过就停在这里，生产文件未动

# ④ 替换
sudo install -o root -g root -m 440 /tmp/sudoers.new /etc/sudoers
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
# 恢复密码登录（在机器上，或走控制台）
sudo cp /etc/ssh/sshd_config.bak.<时间戳> /etc/ssh/sshd_config
sudo sshd -t && sudo systemctl reload ssh

# 恢复免密 sudo
sudo cp /etc/sudoers.bak.<时间戳> /etc/sudoers && sudo visudo -c
```

## 这套做完还有没有事可做

| 项 | 价值 | 说明 |
|---|---|---|
| `fail2ban` | 低 | 密码已关，无密可爆；主要作用是减少日志噪声 |
| 改 SSH 端口 | 很低 | 只避开无差别扫描，不防有目标的攻击；要同步改防火墙和客户端配置 |
| 防火墙限源 IP | 中 | 有固定公网 IP 时最有用 |
| 自动安全更新 | 高 | `apt install unattended-upgrades`，比前面几项都重要 |
| 管理员密码存密码管理器 | 高 | 它只用于 `sudo`，最容易被忘 |

## 记录

| 机器 | 日期 | 结果 |
|---|---|---|
| （占位） | — | 端口 22、密码登录关闭、root 登录关闭、`admin` + 密钥 + 需密码 sudo |
