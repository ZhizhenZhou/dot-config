#!/bin/sh
# ssh 目录与通用配置初始化（幂等，重复执行安全）
#
# 会改动：
#   1. ~/.ssh/ 与 ~/.ssh/control/    确保目录存在且权限为 700
#   2. ~/.ssh/config.common         复制（本地仓库）或下载（远程）通用默认值
#   3. ~/.ssh/askpass-keychain.sh   仅 macOS：复制（本地仓库）或下载（远程）
#   4. ~/.ssh/config                仅在不存在时从 config.example 创建（600），绝不覆盖已有文件

set -eu

SSH_DIR="${SSH_DIR:-$HOME/.ssh}"
REPO_RAW="${REPO_RAW:-https://raw.githubusercontent.com/ZhizhenZhou/dot-config/main/ssh}"
SCRIPT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)

mkdir -p "$SSH_DIR" "$SSH_DIR/control"
chmod 700 "$SSH_DIR" "$SSH_DIR/control"

deploy_file() {
    _name="$1"
    _dest="$2"
    _mode="$3"
    if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/$_name" ]; then
        cp "$SCRIPT_DIR/$_name" "$_dest"
        chmod "$_mode" "$_dest"
        printf 'installed %s (local)\n' "$_dest"
    else
        curl -fsSL -o "$_dest" "$REPO_RAW/$_name"
        chmod "$_mode" "$_dest"
        printf 'installed %s\n' "$_dest"
    fi
}

deploy_file "config.common" "$SSH_DIR/config.common" 600

if [ "$(uname -s)" = "Darwin" ]; then
    deploy_file "askpass-keychain.sh" "$SSH_DIR/askpass-keychain.sh" 700
fi

if [ -e "$SSH_DIR/config" ]; then
    printf 'skip      %s (已存在)\n' "$SSH_DIR/config"
    if ! grep -qsE '^[[:space:]]*Include[[:space:]]+.*config\.common' "$SSH_DIR/config"; then
        printf '\n提示：可在 %s 末尾加入以下两行以复用通用默认值：\n' "$SSH_DIR/config"
        printf '  Host *\n      Include config.common\n'
    fi
else
    if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/config.example" ]; then
        cp "$SCRIPT_DIR/config.example" "$SSH_DIR/config"
    else
        curl -fsSL -o "$SSH_DIR/config" "$REPO_RAW/config.example"
    fi
    chmod 600 "$SSH_DIR/config"
    printf 'created   %s (请将其中 <...> 替换为本机实际值)\n' "$SSH_DIR/config"
fi
