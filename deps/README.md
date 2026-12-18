# deps

各平台用各自顺手的方式把依赖装齐即可，不强制统一包管理器或版本管理器。

## macOS：Homebrew `Brewfile`

包含 `git`、`curl`、`neovim`、`ripgrep`、`node`、`shellcheck` 及 Nerd Font 字体：

```bash
brew bundle --file=deps/Brewfile
```

检查是否有缺漏：`brew bundle check --file=deps/Brewfile`。

## Linux / WSL（Debian / Ubuntu）

```bash
# 系统级基础工具、treesitter 编译依赖与常用 CLI
sudo apt update && sudo apt install -y zsh curl git gcc make unzip ripgrep shellcheck
```

- **Node.js ≥ 20**：只要本机有满足版本的 `node` 即可（官方安装包、NodeSource、`fnm`、`nvm` 等任选，不强制统一）。
- **Neovim ≥ 0.12**：Debian 12 / Ubuntu 24.04 自带源版本偏低时，用 [neovim/neovim-install.sh](../neovim/neovim-install.sh) 装官方最新版。
- **Nerd Font**：WSL 下直接装在 Windows 宿主机终端即可。
