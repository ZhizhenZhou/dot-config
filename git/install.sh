#!/bin/sh
# git 通用配置接入（幂等，重复执行安全）
#
# 会改动：
#   1. ~/.gitconfig.common  本地仓库软链（或远程下载覆盖）通用默认值
#   2. ~/.gitconfig         追加 [include] 引入 ~/.gitconfig.common 与 ~/.gitconfig.local（已存在则跳过）

set -eu

REPO_RAW="${REPO_RAW:-https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/git}"
SCRIPT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)
GITCONFIG="${GITCONFIG:-$HOME/.gitconfig}"
GITCONFIG_COMMON="${GITCONFIG_COMMON:-$HOME/.gitconfig.common}"
GITCONFIG_LOCAL="${GITCONFIG_LOCAL:-$HOME/.gitconfig.local}"

if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/gitconfig.common" ]; then
    ln -sfn "$SCRIPT_DIR/gitconfig.common" "$GITCONFIG_COMMON"
    printf 'linked    %s -> %s\n' "$GITCONFIG_COMMON" "$SCRIPT_DIR/gitconfig.common"
else
    curl -fsSL -o "$GITCONFIG_COMMON" "$REPO_RAW/gitconfig.common"
    printf 'installed %s\n' "$GITCONFIG_COMMON"
fi

ensure_include() {
    _target="$1"
    [ -f "$GITCONFIG" ] || touch "$GITCONFIG"
    if grep -qsE "^[[:space:]]*path[[:space:]]*=[[:space:]]*${_target}\$" "$GITCONFIG"; then
        printf 'skip      [include] %s\n' "$_target"
    else
        if [ -s "$GITCONFIG" ] && [ -n "$(tail -c 1 "$GITCONFIG")" ]; then
            printf '\n' >> "$GITCONFIG"
        fi
        printf '[include]\n\tpath = %s\n' "$_target" >> "$GITCONFIG"
        printf 'added     [include] %s (-> %s)\n' "$_target" "$GITCONFIG"
    fi
}

# shellcheck disable=SC2088
ensure_include "~/.gitconfig.common"
# shellcheck disable=SC2088
ensure_include "~/.gitconfig.local"

if [ ! -f "$GITCONFIG_LOCAL" ]; then
    printf '\n提示：请创建 %s 填入本机姓名与邮箱（模板见 git/gitconfig.local.example）。\n' "$GITCONFIG_LOCAL"
fi
