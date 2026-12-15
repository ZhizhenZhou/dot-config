# git

将通用的 Git 行为默认值（[gitconfig.common](./gitconfig.common)）与本机真实身份（`~/.gitconfig.local`）分离，通过 Git 原生 `[include]` 拼接。

## 应用配置

**已 clone 本仓库（推荐，软链双向同步）：**

```bash
sh git/install.sh
```

**无本地仓库，远程初始化：**

```bash
sh -c "$(curl -fsSL https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/git/install.sh)"
```

## 填入本机身份（不进 git）

```bash
cp git/gitconfig.local.example ~/.gitconfig.local
$EDITOR ~/.gitconfig.local
```

公开项目建议填 GitHub 提供的 `noreply` 邮箱（`<id>+<username>@users.noreply.github.com`），并在 GitHub `Settings → Emails` 开启 **Keep my email addresses private**（以及可选 **Block command line pushes that expose my email**），防止真实邮箱随 commit 历史泄露。

若同一台机器区分个人与工作项目，可在 `~/.gitconfig.local` 中加 `[includeIf "gitdir:~/work/"]`。
