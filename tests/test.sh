#!/usr/bin/env bash
# 跨平台回归测试套件（macOS / Linux 通用，离线运行，不触碰真实 $HOME）
set -eu

REPO="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
cleanup() {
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
  "$REPO/neovim/nvim_config.sh" \
  "$REPO/git/install.sh"
bash -n "$REPO/neovim/neovim-install.sh" "$REPO/tests/test.sh"

shellcheck \
  "$REPO/ssh/askpass-keychain.sh" \
  "$REPO/ssh/install.sh" \
  "$REPO/zsh/install.sh" \
  "$REPO/zsh/proxy.sh" \
  "$REPO/neovim/nvim_config.sh" \
  "$REPO/neovim/neovim-install.sh" \
  "$REPO/git/install.sh" \
  "$REPO/tests/test.sh"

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
mkdir -p "$T/omz/custom/plugins/zsh-autosuggestions/.git" "$T/omz/custom/plugins/zsh-syntax-highlighting/.git"
printf 'ZSH_THEME="robbyrussell"\nplugins=(git)\n' > "$T/zdot/.zshrc"
SHELL=/bin/bash ZDOTDIR="$T/zdot" ZSH_CUSTOM="$T/omz/custom" \
  sh "$REPO/zsh/install.sh" >/dev/null 2>"$T/zsh_err"
grep -q "warning: current SHELL" "$T/zsh_err"
[ -L "$T/omz/custom/themes/zzz.zsh-theme" ]
grep -q '^ZSH_THEME="zzz"$' "$T/zdot/.zshrc"
grep -q '^plugins=(git z zsh-autosuggestions zsh-syntax-highlighting)$' "$T/zdot/.zshrc"
out_zsh2=$(SHELL=/bin/bash ZDOTDIR="$T/zdot" ZSH_CUSTOM="$T/omz/custom" sh "$REPO/zsh/install.sh" 2>/dev/null)
printf '%s\n' "$out_zsh2" | grep -q "skip"

zsh -c "autoload -Uz colors && colors; source \"$REPO/zsh/zzz.zsh-theme\"; [ -n \"\$PROMPT\" ] && [ -n \"\$RPROMPT\" ]"

mkdir -p "$T/mock_nc_bin"
cat > "$T/mock_nc_bin/nc" <<'EOF'
#!/bin/sh
[ "$3" = "7890" ]
EOF
chmod +x "$T/mock_nc_bin/nc"

PATH="$T/mock_nc_bin:$PATH" zsh -c "
  set -e
  PROXY_PORTS='65432 7890'
  source '$REPO/zsh/proxy.sh'
  [ \"\$https_proxy\" = 'http://127.0.0.1:7890' ]
  [ \"\$no_proxy\" = '127.0.0.1,localhost,::1' ]
  [ -z \"\${_port:-}\" ] && [ -z \"\${_auto_port:-}\" ]
  if proxy on abc 2>/dev/null; then exit 1; fi
  proxy status | grep -q '7890: listening'
  proxy off >/dev/null
  [ -z \"\${https_proxy:-}\" ]
"

echo "==> 5. ssh 模块（install.sh + config Include 分层 + askpass-keychain.sh）测试"
HOME="$T/home" SSH_DIR="$T/home/.ssh" sh "$REPO/ssh/install.sh" >/dev/null
[ -d "$T/home/.ssh/control" ]
[ -L "$T/home/.ssh/config.common" ]
[ -f "$T/home/.ssh/config" ]
if [ "$OS" = "Darwin" ]; then
  [ -L "$T/home/.ssh/askpass-keychain.sh" ]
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

echo "==> 6. git 模块与 deps/mise.toml 校验"
HOME="$T/home" sh "$REPO/git/install.sh" >/dev/null
[ -L "$T/home/.gitconfig.common" ]
grep -q 'path = ~/.gitconfig.common' "$T/home/.gitconfig"
grep -q 'path = ~/.gitconfig.local' "$T/home/.gitconfig"
# 二次执行幂等
before_git=$(wc -l < "$T/home/.gitconfig")
HOME="$T/home" sh "$REPO/git/install.sh" >/dev/null
[ "$before_git" -eq "$(wc -l < "$T/home/.gitconfig")" ]

cat > "$T/home/.gitconfig.local" <<'EOF'
[user]
    name = Test User
    email = test@example.com
[init]
    defaultBranch = trunk
EOF
[ "$(HOME="$T/home" git config --file "$T/home/.gitconfig" --includes --get user.name)" = "Test User" ]
[ "$(HOME="$T/home" git config --file "$T/home/.gitconfig" --includes --get init.defaultBranch)" = "trunk" ]
[ "$(HOME="$T/home" git config --file "$T/home/.gitconfig" --includes --get pull.rebase)" = "true" ]

if command -v python3 >/dev/null 2>&1; then
  python3 -c "
import sys
if sys.version_info >= (3, 11):
    import tomllib
    with open('$REPO/deps/mise.toml', 'rb') as f:
        data = tomllib.load(f)
    assert 'tools' in data
"
fi

echo "ALL_TESTS_PASSED ($OS/$ARCH)"
