#!/bin/sh
# zsh + oh-my-zsh 一键配置（幂等，重复执行安全）
#
# 会改动：
#   1. $ZSH_CUSTOM/plugins/  克隆 zsh-autosuggestions、zsh-syntax-highlighting（已存在则跳过）
#   2. $ZSH_CUSTOM/themes/   下载 zzz.zsh-theme（每次覆盖，保证与仓库一致）
#   3. $ZDOTDIR/.zshrc       改写 ZSH_THEME 与 plugins= 两行（已配置则跳过；改写前备份为 .zshrc.bak.<时间戳>）

set -eu

err() { printf '\033[31mError\033[0m: %s\n' "$*" >&2; }

command -v zsh >/dev/null 2>&1 || { err "please install zsh first."; exit 1; }
if [ -z "${SHELL:-}" ] || [ "${SHELL#*zsh}" = "${SHELL:-}" ]; then
    printf 'warning: current SHELL (%s) is not zsh; if you just ran chsh, re-login to take effect.\n' "${SHELL:-<unset>}" >&2
fi
[ -d "${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}" ] || { err "please install oh-my-zsh first. see: zsh/README.md"; exit 1; }
ZSH_CUSTOM="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"
# 尊重 zsh 的 ZDOTDIR：设了它，.zshrc 就不在 $HOME 下
ZDOTDIR="${ZDOTDIR:-$HOME}"
ZSHRC="$ZDOTDIR/.zshrc"
REPO_RAW="${REPO_RAW:-https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/zsh}"

[ -f "$ZSHRC" ] || { err "$ZSHRC not found."; exit 1; }

# --- 插件：已存在则跳过，绝不重装 ---

ensure_plugin() {
    _name="$1"
    _url="$2"
    _dir="$ZSH_CUSTOM/plugins/$_name"
    if [ -d "$_dir/.git" ]; then
        printf 'skip      %s (已存在)\n' "$_name"
    else
        git clone --depth 1 -q "$_url" "$_dir"
        printf 'installed %s\n' "$_name"
    fi
}

ensure_plugin "zsh-autosuggestions" "https://github.com/zsh-users/zsh-autosuggestions.git"
ensure_plugin "zsh-syntax-highlighting" "https://github.com/zsh-users/zsh-syntax-highlighting.git"

# --- 主题：本地同目录存在则优先复制，否则从仓库下载（目录不存在则创建） ---

mkdir -p "$ZSH_CUSTOM/themes"
SCRIPT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)
if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/zzz.zsh-theme" ]; then
    cp "$SCRIPT_DIR/zzz.zsh-theme" "$ZSH_CUSTOM/themes/zzz.zsh-theme"
    printf 'installed theme zzz.zsh-theme (local)\n'
else
    curl -fsSL -o "$ZSH_CUSTOM/themes/zzz.zsh-theme" "$REPO_RAW/zzz.zsh-theme"
    printf 'installed theme zzz.zsh-theme\n'
fi

# --- $ZSHRC：已配置则跳过 ---

if grep -q '^ZSH_THEME="zzz"' "$ZSHRC" \
    && grep -q '^plugins=(git z zsh-autosuggestions zsh-syntax-highlighting)' "$ZSHRC"; then
    printf 'skip      %s (已配置)\n' "$ZSHRC"
else
    backup="$ZSHRC.bak.$(date +%Y%m%d-%H%M%S)"
    cp "$ZSHRC" "$backup"
    # -i.bak2 在 GNU/BSD sed 上行为一致；改写成功后删掉 sed 的临时副本，保留 cp 的备份
    sed -i.bak2 \
        -e 's/^ZSH_THEME=.*/ZSH_THEME="zzz"/' \
        -e 's/^plugins=(.*/plugins=(git z zsh-autosuggestions zsh-syntax-highlighting)/' \
        "$ZSHRC"
    rm -f "$ZSHRC.bak2"
    printf 'installed %s (备份: %s)\n' "$ZSHRC" "$backup"

    # 校验：文件里没有这两行时 sed 不会改任何东西，不能假装成功
    grep -q '^ZSH_THEME="zzz"' "$ZSHRC" \
        || printf 'warning: %s 中没有 ZSH_THEME= 行，主题未应用\n' "$ZSHRC" >&2
    grep -q '^plugins=(git z zsh-autosuggestions zsh-syntax-highlighting)' "$ZSHRC" \
        || printf 'warning: %s 中没有 plugins=( 行，插件未启用\n' "$ZSHRC" >&2
fi

printf '\n完成。重启终端或执行: source ~/.zshrc\n'
