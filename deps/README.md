# deps

声明式管理运行环境与常用 CLI 依赖，避免换新机或重装 WSL 时逐条对照表格手动安装。

## macOS：Homebrew `Brewfile`

包含 `git`、`curl`、`neovim`、`ripgrep`、`node`、`shellcheck` 及 Nerd Font 字体：

```bash
brew bundle --file=deps/Brewfile
```

检查是否有缺漏：`brew bundle check --file=deps/Brewfile`。

## Linux / WSL（或跨平台统一版本）：`mise`

Ubuntu / Debian 自带源里的 `neovim` 和 `node` 版本往往过旧，建议用 [mise](https://mise.jdx.dev/) 统一管理用户态工具版本；系统级编译依赖仍走发行版包管理器：

```bash
# 1. 系统级基础工具与 treesitter 编译依赖（Debian / Ubuntu）
sudo apt update && sudo apt install -y zsh curl git gcc make unzip

# 2. 接入声明式配置（已 clone 本仓库时用软链，否则 curl 复制）
mkdir -p ~/.config/mise
ln -sfn "$(pwd)/deps/mise.toml" ~/.config/mise/config.toml
# 或远程下载：
# curl -fsSL -o ~/.config/mise/config.toml https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/deps/mise.toml

# 3. 按清单安装（node、ripgrep 等）
mise install
```

> 若在 Linux/WSL 上未用 `mise` 管 Neovim 版本，可用 [neovim/neovim-install.sh](../neovim/neovim-install.sh) 下载官方最新版（≥ 0.12）。
