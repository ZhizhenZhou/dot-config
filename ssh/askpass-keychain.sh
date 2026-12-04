#!/bin/sh
# 从系统安全存储取一条密码，供 SSH_ASKPASS 使用。
#
# 白名单式：只有登记在 ~/.ssh/askpass-hosts 里的主机才会拿到密码。
# 未登记 → 直接失败，避免把 A 服务器的密码发到 B 服务器（既登不上，又泄露凭据）。
#
# ~/.ssh/askpass-hosts 每行一台（支持只写主机名，或 user@主机名 精确限定账号）：
#   <主机名>         <Keychain账户>:<Keychain名称>
#   <user>@<主机名>  <Keychain账户>:<Keychain名称>
# 例：
#   host.example.com       <account>:<service>
#   shared@host.example.com <account>:<service>
#
# 存入密码（macOS）：
#   security add-generic-password -a <账户> -s <名称> -w
#
# 完整接线方式见 ssh-passwordless-setup.md。

set -u

[ "$(uname -s)" = "Darwin" ] || {
    printf 'askpass-keychain.sh 只支持 macOS（依赖 security 命令）。\n' >&2
    printf 'Linux 请用 secret-tool / 文件方案，见 ssh-passwordless-setup.md。\n' >&2
    exit 1
}

# ssh 调用 askpass 时会把提示符作为 $1 传进来。
# 常见格式：
#   user@host.example.com's password:
#   (user@host.example.com) Password:
prompt="${1:-}"
registry="${SSH_ASKPASS_HOSTS:-$HOME/.ssh/askpass-hosts}"

clean_prompt=$(printf '%s' "$prompt" | sed 's/:[[:space:]]*$//')
host=$(printf '%s' "$clean_prompt" | sed -n "s/^[^@]*@\([^ ')]*\).*/\1/p")
[ -n "$host" ] || {
    printf 'askpass: 无法从提示符解析主机名 (prompt=%s)\n' "$prompt" >&2
    exit 1
}
prefix=${clean_prompt%%@*}
user=${prefix##*[ (]}

[ -r "$registry" ] || {
    printf 'askpass: 白名单不存在或不可读: %s\n' "$registry" >&2
    exit 1
}

entry=$(awk -v u="$user" -v h="$host" '
  $1 ~ /^#/ || NF < 2 { next }
  u != "" && $1 == (u "@" h) { exact = $2; exit }
  $1 == h && fallback == "" { fallback = $2 }
  END { print (exact != "" ? exact : fallback) }
' "$registry")
[ -n "$entry" ] || {
    printf 'askpass: %s 未登记，拒绝提供密码（登记表: %s）\n' "${user:+$user@}$host" "$registry" >&2
    exit 1
}

account=${entry%%:*}
service=${entry#*:}
case "$account" in ''|"$entry") printf 'askpass: 白名单条目缺少 "账户:名称": %s\n' "$entry" >&2; exit 1 ;; esac
[ -n "$service" ] || { printf 'askpass: 白名单条目缺少 Keychain 名称: %s\n' "$entry" >&2; exit 1; }

security find-generic-password -a "$account" -s "$service" -w 2>/dev/null || {
    printf 'askpass: Keychain 取不到 %s / %s\n' "$account" "$service" >&2
    exit 1
}
