#!/usr/bin/env bash
# 跨平台回归测试套件（macOS / Linux 通用，离线运行，不触碰真实 $HOME）
set -eu

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(mktemp -d)"
cleanup() {
  if [ -n "${PROXY_SERVER_PID:-}" ]; then
    kill "$PROXY_SERVER_PID" 2>/dev/null || true
    wait "$PROXY_SERVER_PID" 2>/dev/null || true
  fi
  chmod -R u+rwx "$T" 2>/dev/null || true
  rm -rf "$T"
}
trap cleanup EXIT

echo "==> 1. 语法与 ShellCheck 检查"
sh -n \
  "$REPO/ssh/askpass-keychain.sh" \
  "$REPO/ssh/install.sh" \
  "$REPO/zsh/install.sh" \
  "$REPO/zsh/proxy.sh" \
  "$REPO/neovim/nvim_config.sh"
bash -n "$REPO/neovim/neovim-install.sh" "$REPO/.github/scripts/test.sh"

shellcheck \
  "$REPO/ssh/askpass-keychain.sh" \
  "$REPO/ssh/install.sh" \
  "$REPO/zsh/install.sh" \
  "$REPO/zsh/proxy.sh" \
  "$REPO/neovim/nvim_config.sh" \
  "$REPO/neovim/neovim-install.sh" \
  "$REPO/.github/scripts/test.sh"

echo "==> 2. neovim-install.sh 路径安全与端到端测试"
help_out=$(bash "$REPO/neovim/neovim-install.sh" --help)
printf '%s\n' "$help_out" | grep -q "NVIM_INSTALL_DIR"
printf '%s\n' "$help_out" | grep -q "NVIM_BIN_DIR"
printf '%s\n' "$help_out" | grep -q "NVIM_VERSION"

OS="$(uname -s)"
ARCH="$(uname -m)"
case "$OS" in
  Darwin) PLAT=macos ;;
  Linux)  PLAT=linux ;;
  *) echo "Unsupported OS: $OS" >&2; exit 1 ;;
esac
case "$ARCH" in
  arm64|aarch64) CPU=arm64 ;;
  x86_64|amd64)  CPU=x86_64 ;;
  *) echo "Unsupported ARCH: $ARCH" >&2; exit 1 ;;
esac
ASSET_STEM="nvim-${PLAT}-${CPU}"

mkdir -p "$T/fake_pkg/$ASSET_STEM/bin" "$T/bin" "$T/home"
printf '#!/bin/sh\necho "NVIM v0.12.6"\n' > "$T/fake_pkg/$ASSET_STEM/bin/nvim"
chmod +x "$T/fake_pkg/$ASSET_STEM/bin/nvim"
tar -czf "$T/$ASSET_STEM.tar.gz" -C "$T/fake_pkg" "$ASSET_STEM"

cat > "$T/bin/curl" <<EOF
#!/bin/sh
out=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -o) out="\$2"; shift 2 ;;
    *) shift ;;
  esac
done
cp "$T/\$out" "\$out"
EOF
chmod +x "$T/bin/curl"

expect_refuse() {
  local desc=$1 inst=$2 bin=$3 expected_pat=${4:-^Refusing}
  if HOME="$T/home" PATH="$T/bin:$PATH" NVIM_INSTALL_DIR="$inst" NVIM_BIN_DIR="$bin" \
      bash "$REPO/neovim/neovim-install.sh" --yes >"$T/out" 2>"$T/err"; then
    echo "FAIL (expected refuse): $desc" >&2
    exit 1
  fi
  if grep -qi "cd:" "$T/err"; then
    echo "FAIL (raw cd error leaked for $desc): $(cat "$T/err")" >&2
    exit 1
  fi
  if grep -q "Downloading" "$T/out"; then
    echo "FAIL (entered download before refusing $desc)" >&2
    exit 1
  fi
  grep -qE "$expected_pat" "$T/err" || {
    echo "FAIL (unexpected stderr for $desc): $(cat "$T/err")" >&2
    exit 1
  }
}

# 安全测试：INSTALL_DIR
expect_refuse "INSTALL_DIR=/root" "/root" "$T/home/.local/bin"
expect_refuse "INSTALL_DIR=/root/data" "/root/data" "$T/home/.local/bin"
expect_refuse "INSTALL_DIR=/root/data/nvim" "/root/data/nvim" "$T/home/.local/bin"
expect_refuse "INSTALL_DIR=/opt/homebrew" "/opt/homebrew" "$T/home/.local/bin"
expect_refuse "INSTALL_DIR=/usr/local/Cellar/neovim/0.12.6" "/usr/local/Cellar/neovim/0.12.6" "$T/home/.local/bin"
expect_refuse "INSTALL_DIR=.." "/usr/local/nvim/../../usr/local" "$T/home/.local/bin"

mkdir -p "$T/nonempty_nvim" && touch "$T/nonempty_nvim/keepme"
expect_refuse "non-empty dir without bin/nvim" "$T/nonempty_nvim" "$T/home/.local/bin"
[ -f "$T/nonempty_nvim/keepme" ]

mkdir -p "$T/git_nvim/.git" "$T/git_nvim/bin" && touch "$T/git_nvim/bin/nvim"
expect_refuse ".git repo named nvim" "$T/git_nvim" "$T/home/.local/bin"

mkdir -p "$T/locked" && chmod 000 "$T/locked"
expect_refuse "unreadable ancestor" "$T/locked/data/nvim" "$T/home/.local/bin"

# 安全测试：BIN_DIR
expect_refuse "BIN_DIR=/tmp" "$T/home/.local/opt/nvim" "/tmp" "^Refusing unsafe NVIM_BIN_DIR: /tmp$"
expect_refuse "BIN_DIR=/usr/bin" "$T/home/.local/opt/nvim" "/usr/bin"
expect_refuse "BIN_DIR=/usr/local" "$T/home/.local/opt/nvim" "/usr/local"
expect_refuse "BIN_DIR=/usr/local/sbin" "$T/home/.local/opt/nvim" "/usr/local/sbin"
expect_refuse "BIN_DIR=/root" "$T/home/.local/opt/nvim" "/root"
expect_refuse "BIN_DIR=/root/bin" "$T/home/.local/opt/nvim" "/root/bin"
expect_refuse "BIN_DIR=.." "$T/home/.local/opt/nvim" "$T/home/.local/bin/../bin"

ln -s /usr/bin "$T/link_usr_bin"
expect_refuse "BIN_DIR symlink -> /usr/bin" "$T/home/.local/opt/nvim" "$T/link_usr_bin" "resolved: /usr/bin"

expect_refuse "BIN_DIR inside fresh INSTALL_DIR" "$T/home/fresh-nvim" "$T/home/fresh-nvim/bin" "^Refusing NVIM_BIN_DIR inside NVIM_INSTALL_DIR:"
expect_refuse "BIN_DIR equals INSTALL_DIR" "$T/home/fresh-nvim" "$T/home/fresh-nvim" "^Refusing NVIM_BIN_DIR inside NVIM_INSTALL_DIR:"

mkdir -p "$T/existing-nvim/bin" "$T/existing-nvim/subbin"
touch "$T/existing-nvim/bin/nvim"
ln -s "$T/existing-nvim/subbin" "$T/subbin_into_install"
expect_refuse "BIN_DIR symlink -> INSTALL_DIR/subbin" "$T/existing-nvim" "$T/subbin_into_install" "^Refusing NVIM_BIN_DIR inside NVIM_INSTALL_DIR:"

mkdir -p "$T/home/.local/bin_reg"
printf '#!/bin/sh\necho keep\n' > "$T/home/.local/bin_reg/nvim"
expect_refuse "BIN_DIR/nvim is regular file" "$T/home/.local/opt/nvim" "$T/home/.local/bin_reg"
grep -q "keep" "$T/home/.local/bin_reg/nvim"

# 正常安装 + ~/ 展开 + 软链升级（覆盖旧软链而不自环）
mkdir -p "$T/home/.local/bin" "$T/home/.local/opt/nvim-old/bin"
printf '#!/bin/sh\necho old\n' > "$T/home/.local/opt/nvim-old/bin/nvim"
chmod +x "$T/home/.local/opt/nvim-old/bin/nvim"
ln -s "$T/home/.local/opt/nvim-old/bin/nvim" "$T/home/.local/bin/nvim"

# shellcheck disable=SC2088
HOME="$T/home" PATH="$T/bin:$PATH" NVIM_INSTALL_DIR="~/.local/opt/nvim" NVIM_BIN_DIR="~/.local/bin" \
  bash "$REPO/neovim/neovim-install.sh" --yes >/dev/null
[ -x "$T/home/.local/opt/nvim/bin/nvim" ]
[ -L "$T/home/.local/bin/nvim" ]
[ "$(readlink "$T/home/.local/bin/nvim")" = "$T/home/.local/opt/nvim/bin/nvim" ]
[ ! -L "$T/home/.local/opt/nvim/bin/nvim" ]
"$T/home/.local/bin/nvim" --version | grep -q "NVIM v0.12.6"

echo "==> 3. neovim/nvim_config.sh 测试"
mkdir -p "$T/zdot"
printf '# export EDITOR=vi' > "$T/zdot/.zshenv"
printf '# alias vim=vi\n' > "$T/zdot/.zshrc"
ZDOTDIR="$T/zdot" sh "$REPO/neovim/nvim_config.sh" >/dev/null
grep -q "^export EDITOR='nvim'$" "$T/zdot/.zshenv"
grep -q "^export VISUAL='nvim'$" "$T/zdot/.zshenv"
grep -q "^alias vim='nvim'$" "$T/zdot/.zshrc"
grep -q "^alias vi='nvim'$" "$T/zdot/.zshrc"
[ "$(wc -l < "$T/zdot/.zshenv")" -eq 3 ]
ZDOTDIR="$T/zdot" sh "$REPO/neovim/nvim_config.sh" >/dev/null
[ "$(wc -l < "$T/zdot/.zshenv")" -eq 3 ]

echo "==> 4. zsh 模块（install.sh + zzz.zsh-theme + proxy.sh）测试"
mkdir -p "$T/omz/custom/plugins/fzf-tab/.git"
printf 'ZSH_THEME="robbyrussell"\nplugins=(git)\n' > "$T/zdot/.zshrc"
SHELL=/bin/bash ZDOTDIR="$T/zdot" ZSH_CUSTOM="$T/omz/custom" \
  sh "$REPO/zsh/install.sh" >/dev/null 2>"$T/zsh_err"
grep -q "warning: current SHELL" "$T/zsh_err"
[ -f "$T/omz/custom/themes/zzz.zsh-theme" ] && [ ! -L "$T/omz/custom/themes/zzz.zsh-theme" ]
grep -q '^ZSH_THEME="zzz"$' "$T/zdot/.zshrc"
grep -q '^ZSH_AUTOSUGGEST_STRATEGY=(history completion)$' "$T/zdot/.zshrc"
grep -q '^plugins=(git z fzf fzf-tab zsh-autosuggestions zsh-syntax-highlighting history-substring-search)$' "$T/zdot/.zshrc"
[ "$(grep -c '^ZSH_AUTOSUGGEST_STRATEGY=' "$T/zdot/.zshrc")" -eq 1 ]
out_zsh2=$(SHELL=/bin/bash ZDOTDIR="$T/zdot" ZSH_CUSTOM="$T/omz/custom" sh "$REPO/zsh/install.sh" 2>/dev/null)
printf '%s\n' "$out_zsh2" | grep -q "skip"

zsh -c "autoload -Uz colors && colors; source \"$REPO/zsh/zzz.zsh-theme\"; [ -n \"\$PROMPT\" ] && [ -n \"\$RPROMPT\" ]"

# ---- proxy.sh：自动检测 / 显式配置 / 手动命令 ----
mkdir -p "$T/proxybin_scutil" "$T/proxybin_nolsof" "$T/proxybin_nc" "$T/proxyhome"

cat > "$T/proxybin_scutil/scutil" <<'EOF'
#!/bin/sh
cat <<'OUT'
<dictionary> {
  HTTPEnable : 0
  HTTPSEnable : 0
  SOCKSEnable : 0
}
OUT
EOF
chmod +x "$T/proxybin_scutil/scutil"

cat > "$T/proxybin_nolsof/lsof" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/lsof_called"
exit 1
EOF
chmod +x "$T/proxybin_nolsof/lsof"

cat > "$T/proxybin_nc/nc" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/nc_called"
exit 0
EOF
chmod +x "$T/proxybin_nc/nc"

# 起一个真实的 127.0.0.1 临时监听端口，供监听表检测测试使用
python3 - "$T/proxy_port" <<'PY' &
import socket, sys, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen(5)
with open(sys.argv[1], "w") as f:
    f.write(str(s.getsockname()[1]))
time.sleep(60)
PY
PROXY_SERVER_PID=$!
i=0
while [ ! -s "$T/proxy_port" ] && [ "$i" -lt 50 ]; do
  sleep 0.1
  i=$((i + 1))
done
[ -s "$T/proxy_port" ] || { echo "FAIL: proxy listener did not start" >&2; exit 1; }
PROXY_PORT="$(cat "$T/proxy_port")"
PROXY_BASE_PATH="$T/proxybin_scutil:/usr/bin:/bin:/usr/sbin:/sbin"

# 1) 自动检测：按 PROXY_PORTS 顺序选中真实监听端口（macOS 走 lsof，Linux 走 /proc）
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$PROXY_BASE_PATH" PROXY_PORTS="65535 $PROXY_PORT" \
  zsh -c 'source "$1"; printf "%s|%s|%s|%s\n" "$_PROXY_SOURCE" "$http_proxy" "$all_proxy" "$no_proxy"' \
  sh "$REPO/zsh/proxy.sh")
case "$out" in
  "none|"*|"|"*) echo "FAIL proxy auto detection: $out" >&2; exit 1 ;;
esac
[ "${out#*|}" = "http://127.0.0.1:$PROXY_PORT|socks5://127.0.0.1:$PROXY_PORT|127.0.0.1,localhost,::1" ] || {
  echo "FAIL proxy auto env: $out" >&2; exit 1
}

# 2) 已有代理 env 原样保留
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$PROXY_BASE_PATH" HTTP_PROXY="http://10.0.0.9:8888" PROXY_PORTS="$PROXY_PORT" \
  zsh -c 'source "$1"; printf "%s|%s|%s\n" "$_PROXY_SOURCE" "$HTTP_PROXY" "${http_proxy:-}"' \
  sh "$REPO/zsh/proxy.sh")
[ "$out" = "external|http://10.0.0.9:8888|" ] || { echo "FAIL external env: $out" >&2; exit 1; }

# 3) 显式配置：PROXY_URL / PROXY_SOCKS_URL 优先于 PROXY_HOST
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$PROXY_BASE_PATH" \
  PROXY_URL="http://10.1.1.1:8000" \
  PROXY_SOCKS_URL="socks5://10.1.1.1:8001" \
  PROXY_HOST="10.9.9.9:9000" \
  zsh -c 'source "$1"; printf "%s|%s|%s|%s\n" "$_PROXY_SOURCE" "$http_proxy" "$https_proxy" "$all_proxy"' \
  sh "$REPO/zsh/proxy.sh")
[ "$out" = "explicit|http://10.1.1.1:8000|http://10.1.1.1:8000|socks5://10.1.1.1:8001" ] || {
  echo "FAIL explicit priority: $out" >&2; exit 1
}

# 4) PROXY_URL 单独存在时不写 all_proxy
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$PROXY_BASE_PATH" PROXY_URL="http://10.1.1.1:8000" \
  zsh -c 'source "$1"; printf "%s|%s\n" "$http_proxy" "${all_proxy:-unset}"' sh "$REPO/zsh/proxy.sh")
[ "$out" = "http://10.1.1.1:8000|unset" ] || { echo "FAIL proxy url only: $out" >&2; exit 1; }

# 5) 非法 PROXY_URL 被忽略，退回 PROXY_HOST；无端口时取 PROXY_PORTS 第一个有效端口
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$PROXY_BASE_PATH" \
  PROXY_URL="socks5://10.1.1.1:8000" PROXY_HOST="172.24.0.1" PROXY_PORTS="abc 65432 7890" \
  zsh -c 'source "$1"; printf "%s|%s|%s\n" "$_PROXY_SOURCE" "$http_proxy" "$all_proxy"' sh "$REPO/zsh/proxy.sh")
[ "$out" = "explicit|http://172.24.0.1:65432|socks5://172.24.0.1:65432" ] || {
  echo "FAIL proxy host: $out" >&2; exit 1
}

# 6) PROXY_PORTS 为空时必须跳过监听表，不调用 lsof
: > "$T/lsof_called"
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$T/proxybin_scutil:$T/proxybin_nolsof:/usr/bin:/bin" PROXY_PORTS="" \
  zsh -c 'source "$1"; echo "$_PROXY_SOURCE"' sh "$REPO/zsh/proxy.sh")
[ "$out" = "none" ] || { echo "FAIL empty ports: $out" >&2; exit 1; }
[ ! -s "$T/lsof_called" ] || { echo "FAIL empty ports called lsof" >&2; exit 1; }

# 7) 手动命令：proxy off / proxy on / proxy status / 非法端口
# shellcheck disable=SC2016
env -i HOME="$T/home" PATH="$PROXY_BASE_PATH" PROXY_PORTS="65535 $PROXY_PORT" TEST_PORT="$PROXY_PORT" \
  zsh -c '
    set -e
    source "$1"
    proxy off >/dev/null
    [ -z "${http_proxy:-}" ] && [ -z "${all_proxy:-}" ] && [ -z "${no_proxy:-}" ]
    proxy on >/dev/null
    [ "$https_proxy" = "http://127.0.0.1:$TEST_PORT" ]
    proxy status | grep -q "$TEST_PORT: listening"
    if proxy on abc 2>/dev/null; then exit 1; fi
    proxy on "$TEST_PORT" >/dev/null
    [ "$_PROXY_SOURCE" = manual ]
    proxy off >/dev/null
    [ -z "${http_proxy:-}" ]
  ' sh "$REPO/zsh/proxy.sh"

# 8) 无 /proc 且 lsof 查不到时：自动模式不调用 nc，手动 proxy on 用有界 nc 兜底
sed "s|/proc|$T/nonexistent-proc|g" "$REPO/zsh/proxy.sh" > "$T/proxy-noproxy.sh"
: > "$T/nc_called"
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$T/proxybin_scutil:$T/proxybin_nolsof:/usr/bin:/bin:/usr/sbin:/sbin" PROXY_PORTS="7890" \
  zsh -c 'source "$1"; echo "$_PROXY_SOURCE"' sh "$T/proxy-noproxy.sh")
[ "$out" = "none" ] || { echo "FAIL no-proc auto: $out" >&2; exit 1; }
[ ! -s "$T/nc_called" ] || { echo "FAIL auto mode called nc" >&2; exit 1; }
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$T/proxybin_nc:$T/proxybin_scutil:$T/proxybin_nolsof:/usr/bin:/bin:/usr/sbin:/sbin" PROXY_PORTS="7890" \
  zsh -c 'source "$1"; proxy on >/dev/null; printf "%s|%s\n" "$_PROXY_SOURCE" "$http_proxy"' sh "$T/proxy-noproxy.sh")
[ "$out" = "nc|http://127.0.0.1:7890" ] || { echo "FAIL manual nc fallback: $out" >&2; exit 1; }
grep -q -- "-zn" "$T/nc_called" || { echo "FAIL nc missing -zn: $(cat "$T/nc_called")" >&2; exit 1; }
grep -q "127.0.0.1 7890" "$T/nc_called" || { echo "FAIL nc target: $(cat "$T/nc_called")" >&2; exit 1; }

# 9) 重复 PROXY_PORTS 时 proxy status 只打印一次
# shellcheck disable=SC2016
cnt=$(env -i HOME="$T/home" PATH="$PROXY_BASE_PATH" PROXY_PORTS="$PROXY_PORT $PROXY_PORT" \
  zsh -c 'source "$1"; proxy status' sh "$REPO/zsh/proxy.sh" | grep -c "$PROXY_PORT: listening")
[ "$cnt" -eq 1 ] || { echo "FAIL duplicate ports status count=$cnt" >&2; exit 1; }

# 10) 手动 proxy on 校验残留系统代理（scutil）：丢弃死端口并回退到真实监听端口
mkdir -p "$T/proxybin_stale_scutil" "$T/proxybin_nc_fail"
cat > "$T/proxybin_stale_scutil/scutil" <<'EOF'
#!/bin/sh
cat <<'OUT'
<dictionary> {
  HTTPEnable : 1
  HTTPProxy : 127.0.0.1
  HTTPPort : 7897
  HTTPSEnable : 1
  HTTPSProxy : 127.0.0.1
  HTTPSPort : 7897
  SOCKSEnable : 1
  SOCKSProxy : 127.0.0.1
  SOCKSPort : 7897
}
OUT
EOF
cat > "$T/proxybin_nc_fail/nc" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/nc_stale_called"
exit 1
EOF
chmod +x "$T/proxybin_stale_scutil/scutil" "$T/proxybin_nc_fail/nc"
stale_path="$T/proxybin_stale_scutil:$T/proxybin_nc_fail:/usr/bin:/bin:/usr/sbin:/sbin"
: > "$T/nc_stale_called"
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$stale_path" PROXY_PORTS="$PROXY_PORT" \
  zsh -c 'source "$1"; printf "%s|%s\n" "$_PROXY_SOURCE" "$http_proxy"' sh "$REPO/zsh/proxy.sh")
[ "$out" = "scutil|http://127.0.0.1:7897" ] || { echo "FAIL auto stale scutil: $out" >&2; exit 1; }
[ ! -s "$T/nc_stale_called" ] || { echo "FAIL auto mode called nc for scutil" >&2; exit 1; }
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$stale_path" PROXY_PORTS="$PROXY_PORT" \
  zsh -c 'source "$1"; proxy on >/dev/null; printf "%s|%s\n" "$_PROXY_SOURCE" "$http_proxy"' sh "$REPO/zsh/proxy.sh")
[ "${out#*|}" = "http://127.0.0.1:$PROXY_PORT" ] || { echo "FAIL manual proxy on stale scutil: $out" >&2; exit 1; }
case "${out%%|*}" in
  scutil|none|"") echo "FAIL manual proxy on source: $out" >&2; exit 1 ;;
esac
# 同一 scutil 端口（HTTP/HTTPS/SOCKS 共用）只允许探测一次
[ "$(wc -l < "$T/nc_stale_called" | tr -d ' ')" = "1" ] || {
  echo "FAIL stale scutil nc probe not deduped: $(cat "$T/nc_stale_called")" >&2; exit 1
}

# 11) scutil 端口存活但不在 PROXY_PORTS：手动 proxy on 直接采用 scutil，不探测候选端口
mkdir -p "$T/proxybin_live_scutil"
cat > "$T/proxybin_live_scutil/scutil" <<EOF
#!/bin/sh
cat <<'OUT'
<dictionary> {
  HTTPEnable : 1
  HTTPProxy : 127.0.0.1
  HTTPPort : $PROXY_PORT
  HTTPSEnable : 1
  HTTPSProxy : 127.0.0.1
  HTTPSPort : $PROXY_PORT
  SOCKSEnable : 1
  SOCKSProxy : 127.0.0.1
  SOCKSPort : $PROXY_PORT
}
OUT
EOF
chmod +x "$T/proxybin_live_scutil/scutil"
live_scutil_path="$T/proxybin_live_scutil:$T/proxybin_nc_fail:/usr/bin:/bin:/usr/sbin:/sbin"
: > "$T/nc_stale_called"
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$live_scutil_path" PROXY_PORTS="65432" \
  zsh -c 'source "$1"; proxy on >/dev/null; printf "%s|%s|%s\n" "$_PROXY_SOURCE" "$http_proxy" "$all_proxy"' sh "$REPO/zsh/proxy.sh")
[ "$out" = "scutil|http://127.0.0.1:$PROXY_PORT|socks5://127.0.0.1:$PROXY_PORT" ] || {
  echo "FAIL manual proxy on live scutil: $out" >&2; exit 1
}
[ ! -s "$T/nc_stale_called" ] || { echo "FAIL live scutil unexpectedly called nc" >&2; exit 1; }

# 12) scutil 分协议：存活协议保留，死端口协议被丢弃（避免把死的 SOCKS 端口继续导出）
mkdir -p "$T/proxybin_split_scutil"
cat > "$T/proxybin_split_scutil/scutil" <<EOF
#!/bin/sh
cat <<'OUT'
<dictionary> {
  HTTPEnable : 1
  HTTPProxy : 127.0.0.1
  HTTPPort : $PROXY_PORT
  HTTPSEnable : 1
  HTTPSProxy : 127.0.0.1
  HTTPSPort : $PROXY_PORT
  SOCKSEnable : 1
  SOCKSProxy : 127.0.0.1
  SOCKSPort : 7897
}
OUT
EOF
chmod +x "$T/proxybin_split_scutil/scutil"
split_scutil_path="$T/proxybin_split_scutil:$T/proxybin_nc_fail:/usr/bin:/bin:/usr/sbin:/sbin"
: > "$T/nc_stale_called"
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$split_scutil_path" PROXY_PORTS="65432" \
  zsh -c 'source "$1"; proxy on >/dev/null; printf "%s|%s|%s\n" "$_PROXY_SOURCE" "$http_proxy" "${all_proxy:-}"' sh "$REPO/zsh/proxy.sh")
[ "$out" = "scutil|http://127.0.0.1:$PROXY_PORT|" ] || {
  echo "FAIL manual proxy on split scutil: $out" >&2; exit 1
}
[ "$(wc -l < "$T/nc_stale_called" | tr -d ' ')" = "1" ] || {
  echo "FAIL split scutil dead port probe count: $(cat "$T/nc_stale_called")" >&2; exit 1
}

# 13) bash 兼容（显式配置路径）
# shellcheck disable=SC2016
out=$(env -i HOME="$T/home" PATH="$PROXY_BASE_PATH" PROXY_URL="http://10.1.1.1:8000" \
  bash --noprofile --norc -c 'source "$1"; printf "%s|%s\n" "$_PROXY_SOURCE" "$http_proxy"' bash "$REPO/zsh/proxy.sh")
[ "$out" = "explicit|http://10.1.1.1:8000" ] || { echo "FAIL bash compat: $out" >&2; exit 1; }

echo "==> 5. ssh 模块（install.sh + config Include 分层 + askpass-keychain.sh）测试"
HOME="$T/home" SSH_DIR="$T/home/.ssh" sh "$REPO/ssh/install.sh" >/dev/null
[ -d "$T/home/.ssh/control" ]
[ -f "$T/home/.ssh/config.common" ] && [ ! -L "$T/home/.ssh/config.common" ]
[ -f "$T/home/.ssh/config" ]
if [ "$OS" = "Darwin" ]; then
  [ -x "$T/home/.ssh/askpass-keychain.sh" ] && [ ! -L "$T/home/.ssh/askpass-keychain.sh" ]
fi

# 确认已有 config 不会被二次覆盖
printf '# custom-keep\n' >> "$T/home/.ssh/config"
HOME="$T/home" SSH_DIR="$T/home/.ssh" sh "$REPO/ssh/install.sh" >/dev/null
grep -q '^# custom-keep$' "$T/home/.ssh/config"

# 解析 config.example + config.common（注意 Include 必须显式跟在 Host * 后）
sed \
  -e 's|<alias>|demo|g' \
  -e 's|<actual-hostname>|192.0.2.10|g' \
  -e 's|<username>|alice|g' \
  -e 's|<gateway-hostname>|192.0.2.1|g' \
  -e 's|<work-a-hostname>|192.0.2.2|g' \
  -e 's|<work-b-hostname>|192.0.2.3|g' \
  -e 's|<shared-account>|shared|g' \
  -e 's|<hpc-hostname>|192.0.2.4|g' \
  -e "s|Include config.common|Include $T/home/.ssh/config.common|" \
  "$REPO/ssh/config.example" > "$T/ssh_rendered"
chmod 600 "$T/ssh_rendered"
ssh -F "$T/ssh_rendered" -G gateway | grep -q '^serveraliveinterval 120$'
ssh -F "$T/ssh_rendered" -G otherhost | grep -q '^serveraliveinterval 60$'
ssh -F "$T/ssh_rendered" -G work-b | grep -q '^pubkeyauthentication false$'

if [ "$OS" = "Darwin" ]; then
  cat > "$T/bin/security" <<'EOF'
#!/bin/sh
echo "pw:$3:$5"
EOF
  chmod +x "$T/bin/security"
  cat > "$T/hosts" <<'EOF'
[::1]                   a_v6b:s_v6b
alice@[2001:db8::1]     a_v6u:s_v6u
host.example.com        a_h:s_h
alice@host.example.com  a_u:s_u
EOF
  [ "$(PATH="$T/bin:$PATH" SSH_ASKPASS_HOSTS="$T/hosts" sh "$REPO/ssh/askpass-keychain.sh" "bob@[::1]'s password: ")" = "pw:a_v6b:s_v6b" ]
  [ "$(PATH="$T/bin:$PATH" SSH_ASKPASS_HOSTS="$T/hosts" sh "$REPO/ssh/askpass-keychain.sh" "(alice@[2001:db8::1]) Password: ")" = "pw:a_v6u:s_v6u" ]
  [ "$(PATH="$T/bin:$PATH" SSH_ASKPASS_HOSTS="$T/hosts" sh "$REPO/ssh/askpass-keychain.sh" "(alice@host.example.com) Password: ")" = "pw:a_u:s_u" ]
  [ "$(PATH="$T/bin:$PATH" SSH_ASKPASS_HOSTS="$T/hosts" sh "$REPO/ssh/askpass-keychain.sh" "bob@host.example.com's password: ")" = "pw:a_h:s_h" ]
else
  if sh "$REPO/ssh/askpass-keychain.sh" "bob@host's password: " 2>/dev/null; then
    echo "FAIL: askpass-keychain.sh should fail cleanly on non-Darwin" >&2
    exit 1
  fi
fi

echo "ALL_TESTS_PASSED ($OS/$ARCH)"
