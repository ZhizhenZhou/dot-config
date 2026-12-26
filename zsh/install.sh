#!/bin/sh
# zsh + oh-my-zsh 一键配置（幂等，重复执行安全）
#
# 会改动：
#   1. $ZSH_CUSTOM/plugins/  克隆 fzf-tab（已存在则跳过；zsh-autosuggestions、zsh-syntax-highlighting、fzf、history-substring-search 均已由 OMZ 内置）
#   2. $ZSH_CUSTOM/themes/   复制（本地仓库）或下载（远程）zzz.zsh-theme
#   3. $ZDOTDIR/.zshrc       改写 ZSH_THEME 与 plugins= 两行，并确保启用 ZSH_AUTOSUGGEST_STRATEGY=(history completion)（已配置则跳过；原地改写，不留备份）

set -eu

err() { printf '\033[31mError\033[0m: %s\n' "$*" >&2; }

command -v zsh >/dev/null 2>&1 || { err "please install zsh first."; exit 1; }
command -v fzf >/dev/null 2>&1 || printf 'warning: fzf not found; install it (e.g. brew install fzf) for fzf and fzf-tab plugins.\n' >&2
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

ensure_plugin "fzf-tab" "https://github.com/Aloxaf/fzf-tab.git"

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
    && grep -q '^ZSH_AUTOSUGGEST_STRATEGY=(history completion)' "$ZSHRC" \
    && grep -q '^plugins=(git z fzf fzf-tab zsh-autosuggestions zsh-syntax-highlighting history-substring-search)' "$ZSHRC"; then
    printf 'skip      %s (已配置)\n' "$ZSHRC"
else
    # 原地改写：只有 ZSH_THEME= / plugins=( 两行会被替换；若缺少 ZSH_AUTOSUGGEST_STRATEGY= 则插入到 plugins=( 上方
    # -i.bak2 在 GNU/BSD sed 上行为一致；改写成功后立刻删掉 sed 的临时副本
    sed -i.bak2 \
        -e 's/^ZSH_THEME=.*/ZSH_THEME="zzz"/' \
        -e 's/^plugins=(.*/plugins=(git z fzf fzf-tab zsh-autosuggestions zsh-syntax-highlighting history-substring-search)/' \
        "$ZSHRC"
    rm -f "$ZSHRC.bak2"
    if ! grep -q '^ZSH_AUTOSUGGEST_STRATEGY=' "$ZSHRC"; then
        awk '/^plugins=\(/ && !added { print "ZSH_AUTOSUGGEST_STRATEGY=(history completion)"; added=1 } { print }' "$ZSHRC" > "$ZSHRC.tmp"
        mv "$ZSHRC.tmp" "$ZSHRC"
    else
        sed -i.bak2 's/^ZSH_AUTOSUGGEST_STRATEGY=.*/ZSH_AUTOSUGGEST_STRATEGY=(history completion)/' "$ZSHRC"
        rm -f "$ZSHRC.bak2"
    fi
    printf 'installed %s\n' "$ZSHRC"

    # 校验：文件里没有这两行时 sed 不会改任何东西，不能假装成功
    grep -q '^ZSH_THEME="zzz"' "$ZSHRC" \
        || printf 'warning: %s 中没有 ZSH_THEME= 行，主题未应用\n' "$ZSHRC" >&2
    grep -q '^ZSH_AUTOSUGGEST_STRATEGY=(history completion)' "$ZSHRC" \
        || printf 'warning: %s 中未设置 ZSH_AUTOSUGGEST_STRATEGY=(history completion)\n' "$ZSHRC" >&2
    grep -q '^plugins=(git z fzf fzf-tab zsh-autosuggestions zsh-syntax-highlighting history-substring-search)' "$ZSHRC" \
        || printf 'warning: %s 中没有 plugins=( 行，插件未启用\n' "$ZSHRC" >&2
fi

printf '\n完成。重启终端或执行: source ~/.zshrc\n'
