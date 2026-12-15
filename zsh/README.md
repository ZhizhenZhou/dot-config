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

**已 clone 本仓库（推荐，主题自动建软链保持同步）：**

```bash
sh zsh/install.sh
```

**无本地仓库，远程初始化：**

```bash
sh -c "$(curl -fsSL https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/zsh/install.sh)"
```

## 可选

### 隐藏 prompt 中的用户名

主题默认显示 `用户名@主机名`，以下方式隐藏：

```bash
echo "export PROMPT_HIDE_USER=1" >> ~/.zshenv
```

### 终端代理

把 [proxy.sh](./proxy.sh) 软链或复制到任意位置（推荐软链到 `~/.config/zsh/proxy.sh` 或复制到 `~/.oh-my-zsh/custom/`），
在 `~/.zshenv` 设置候选端口（本机值，不要提交进仓库），并在 `~/.zshrc` 末尾加载（路径按实际位置替换）：

```bash
# ~/.zshenv
export PROXY_PORTS="<端口1> <端口2>"   # 只有一个端口就写一个
```

```bash
# ~/.zshrc 末尾
[ -f <路径>/proxy.sh ] && source <路径>/proxy.sh
```

装了多个代理客户端时把端口都列进来，按顺序取第一个在监听的。
候选端口必须是 **mixed 端口**（同一端口同时接受 HTTP CONNECT 和 SOCKS5）。若你的客户端把 HTTP / SOCKS 分开监听，只填 HTTP 端口，并自行清掉 `all_proxy` / `ALL_PROXY`。

可用命令：

- `proxy on`：自动挑一个在监听的端口；也可以 `proxy on <端口>` 临时指定
- `proxy off`：清除代理变量
- `proxy status`：显示当前状态，并列出各候选端口是否在监听

新开终端时有候选端口在监听则自动开启，一个都没有就保持关闭。
