# ZZZ's computer configuration.

macOS / Linux(WSL) 个人环境的引导配置：zsh、neovim、ssh、git 与基础依赖。
各组件的安装与配置相互独立，脚本幂等可重复执行；本地 `git clone` 后运行安装脚本会对通用配置文件自动建立软链（远程 `curl` 单脚本执行仍保留兜底）。

> **安全模型**：仓库只存**模板**（`*.example`）和**通用脚本/默认值**（`*.common`）。
> 真实主机名、账号、密钥一律留在本机，不进 git —— 由根目录 `.gitignore` 强制。

## 仓库结构

| 目录 | 内容 | 文档 |
|---|---|---|
| `zsh/` | oh-my-zsh 插件、自定义主题 `zzz`、终端代理开关模板 | [zsh/README.md](./zsh/README.md) |
| `neovim/` | neovim 安装脚本、`EDITOR` / `VISUAL` 与 alias 接入 | [neovim/README.md](./neovim/README.md) |
| `ssh/` | `Include` 分层模板（`config.common`）、SSH_ASKPASS 免密方案 | [ssh/README.md](./ssh/README.md) |
| `git/` | `gitconfig.common` 通用配置、`[include]` 本地身份模板 | [git/README.md](./git/README.md) |
| `deps/` | macOS `Brewfile` 与跨平台 `mise.toml` 声明式依赖清单 | [deps/README.md](./deps/README.md) |

neovim 的配置本体在另一个仓库：[ZhizhenZhou/neovim-config](https://github.com/ZhizhenZhou/neovim-config)。

## 设计原则

1. **模板进仓库，真实值留本机** —— `config.example` 只含占位符；密码走系统级安全存储
   （Keychain / GNOME Keyring / DPAPI），永不出现在脚本或 dotfile 里。
2. **幂等可重复** —— 所有脚本可重复执行，已存在的组件跳过而不是重装。
3. **副作用先声明** —— 脚本头部注释列明会改动哪些文件。
