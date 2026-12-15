# ssh

## 优先级：能用公钥就别用密码

| 场景 | 方案 |
|---|---|
| 自己独占的机器（VPS / 云主机） | **公钥**，并在服务端关掉 `PasswordAuthentication` |
| 多人共享账号、只有密码 | `ControlMaster` 复用 + [askpass 白名单](./ssh-passwordless-setup.md) |
| 两者都不行 | 老实输密码 |

`SSH_ASKPASS` 是为最后一行兜底的机制，**不是默认配置**。
把它做成全局开关会波及所有服务器，尤其不要设 `SSH_ASKPASS_REQUIRE=force`——原因见
[失败模式](./ssh-passwordless-setup.md#失败模式必读)。

自己独占的机器怎么从「密码登录」收紧到「只认私钥」，见
[server-hardening.md](./server-hardening.md)：

1. 公钥 → 关密码 → 关 root → 普通用户 + 需密码的 sudo
2. 打补丁：清积压 → 装 `unattended-upgrades` → 只吃安全源、不自动重启

含每步验证、回滚和踩过的坑（conffile 被覆盖、`kexec` 提问、`oldstable` 判断等）。

## 密钥

```bash
ssh-keygen -t ed25519 -C "you@example.com"
ssh-copy-id -i ~/.ssh/id_ed25519.pub <user>@<host>
```

`ssh/config` 里的 `IdentityFile` 指向它。仓库模板仍保留 `id_rsa` 只是因为很多既有环境是 RSA；
新环境一律用 Ed25519。

### `-t ed25519` 必须写吗

不必须，但写上没有坏处。`ssh-keygen` 的默认算法随版本变：

| OpenSSH | 不写 `-t` 时默认生成 |
|---|---|
| < 9.5 | RSA（通常 3072） |
| ≥ 9.5 | **Ed25519** |

所以脚本/文档里显式写 `-t ed25519` 的理由是**兼容性**：同一行命令拿到旧发行版（如 Debian 12 的 9.2）上也能得到同样结果，而不是默默变成 RSA。
若确认本机已是 9.5+，`ssh-keygen -C "you@example.com"` 就够。

例外：极旧的服务端（OpenSSH < 6.5、部分网络设备 / 老旧 GitLab）不认 Ed25519，
退回 `ssh-keygen -t rsa -b 4096` 或 `-t ecdsa`。

## 配置

使用 `Include` 分层：本机真实主机写在 `~/.ssh/config`（不进 git），末尾通过 `Host *` + `Include config.common` 复用仓库里持续维护的通用默认值。

**方式 A：已 clone 本仓库（推荐，软链双向同步）**

```bash
sh ssh/install.sh
```

**方式 B：无本地仓库，远程初始化**

```bash
sh -c "$(curl -fsSL https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/ssh/install.sh)"
```

首次生成 `~/.ssh/config` 后用 `$EDITOR ~/.ssh/config` 把所有 `<...>` 替换为本机实际值。

> `~/.ssh/control` 必须存在，`ControlPath ~/.ssh/control/%C` 才能建立 socket；`Include config.common` 前必须保留 `Host *`，否则会被上一条 `Host` 块吞掉作用域。

## 密码自动填充

无法用公钥登录时见 [ssh-passwordless-setup.md](./ssh-passwordless-setup.md)，覆盖 macOS / Linux / Windows。
仓库附带的 `askpass-keychain.sh` 是其中的 macOS 版实现，`askpass-hosts.example` 是白名单模板。

核心约束：**白名单式**。只有登记在 `~/.ssh/askpass-hosts` 里的主机才会拿到密码；
有 TTY 时一律正常弹框，askpass 不参与。

## 排错：环境变量为什么改了不生效

| 层 | 谁设的 | 清除方式 |
|---|---|---|
| ① 进程继承 | 父进程 | 重启终端 / 重启 app |
| ② shell 启动文件 | `~/.zshenv` 等 | 改文件，新开 shell 生效 |
| ③ launchd 全局 | `launchctl setenv` | `launchctl unsetenv` |

`.zshenv` 只管第 ② 层。从旧窗口继承来的值会一路传给所有子进程，包括 agent 和脚本。
