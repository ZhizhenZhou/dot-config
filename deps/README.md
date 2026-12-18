# deps

按各平台自己的包管理器安装常用 CLI 与运行依赖，不强行引入跨平台统一层。

## macOS：Homebrew `Brewfile`

包含 `git`、`curl`、`neovim`、`ripgrep`、`fnm`（Node 版本管理）、`shellcheck` 及 Nerd Font 字体：

```bash
brew bundle --file=deps/Brewfile
```

检查是否有缺漏：`brew bundle check --file=deps/Brewfile`。

## Linux / WSL（Debian / Ubuntu）

```bash
# 1. 系统级基础工具、treesitter 编译依赖与 ripgrep
sudo apt update && sudo apt install -y zsh curl git gcc make unzip ripgrep shellcheck

# 2. Node.js ≥ 20（Ubuntu/Debian 自带源通常过旧，用 fnm 装 LTS）
curl -fsSL https://fnm.vercel.app/install | bash
fnm install --lts
```

> Debian 12 / Ubuntu 24.04 自带源的 `neovim` 低于 0.12，请用 [neovim/neovim-install.sh](../neovim/neovim-install.sh) 安装官方最新版；Nerd Font 在 WSL 下装在 Windows 宿主机终端即可。
