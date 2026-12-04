# shellcheck shell=sh
# 终端代理开关（macOS / Linux 通用，可选组件）
#
# 用法：
#   1. 设置候选端口（建议放 ~/.zshenv，本机值不进仓库）：
#        PROXY_PORTS="<端口1> <端口2>"   # 按顺序取第一个在监听的；只有一个端口就写一个
#   2. 在 ~/.zshrc（或 ~/.bashrc）里 source 本文件
#   3. 新开终端：有候选端口在监听就自动开启，否则保持关闭
#   4. 手动切换：proxy on [端口] / proxy off / proxy status
#
# 只对 source 它的交互式 shell 生效，不影响非交互脚本与 cron。
# 前置假设：候选端口必须是 mixed 端口（同一端口同时接受 HTTP CONNECT 和 SOCKS5）。
# 若客户端把 HTTP / SOCKS 分开监听，只填 HTTP 端口，并自行 unset all_proxy ALL_PROXY。

PROXY_PORTS="${PROXY_PORTS:-}"

_is_valid_port() {
  case "${1:-}" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

# 端口是否在监听：优先 nc，没有 nc 时退回 bash 的 /dev/tcp（Linux）
_port_live() {
  _is_valid_port "${1:-}" || return 1
  if command -v nc >/dev/null 2>&1; then
    nc -z 127.0.0.1 "$1" >/dev/null 2>&1
  else
    bash -c "exec 3<>/dev/tcp/127.0.0.1/$1" 2>/dev/null
  fi
}

# 选端口：显式参数 > PROXY_PORTS 里第一个在监听的
_pick_port() {
  if [ -n "${1:-}" ]; then
    _is_valid_port "$1" || return 1
    printf '%s\n' "$1"
    return 0
  fi
  for _pp in $(printf '%s\n' "$PROXY_PORTS"); do
    if _port_live "$_pp"; then
      printf '%s\n' "$_pp"
      unset _pp
      return 0
    fi
  done
  unset _pp
  return 1
}

_proxy_on() {
  _port=$(_pick_port "${1:-}") || {
    printf '没有有效的代理端口可用（输入=%s，PROXY_PORTS=%s）。\n' "${1:-<自动>}" "${PROXY_PORTS:-<未设>}" >&2
    printf '代理客户端启动后重试，或用 proxy on <端口> 指定。\n' >&2
    unset _port
    return 1
  }
  export https_proxy="http://127.0.0.1:$_port"
  export http_proxy="$https_proxy"
  export all_proxy="socks5://127.0.0.1:$_port"
  # 大小写都设：Go / npm / 部分 Java 工具只读大写，curl 则刻意忽略 HTTP_PROXY
  export HTTPS_PROXY="$https_proxy"
  export HTTP_PROXY="$http_proxy"
  export ALL_PROXY="$all_proxy"
  export no_proxy="127.0.0.1,localhost,::1"
  export NO_PROXY="$no_proxy"
  unset _port
}

# 公开别名：交互时不用敲下划线
proxy_on() { _proxy_on "$@"; }

proxy_off() {
  unset https_proxy http_proxy all_proxy no_proxy NO_PROXY
  unset HTTPS_PROXY HTTP_PROXY ALL_PROXY
}

proxy() {
  case "${1:-status}" in
    on)
      _want="${2:-}"
      if ! _proxy_on "$_want"; then
        unset _want
        return 1
      fi
      [ -n "$_want" ] && ! _port_live "$_want" \
        && printf 'warning: 127.0.0.1:%s 当前没有监听\n' "$_want" >&2
      unset _want
      printf 'proxy ON  %s\n' "$https_proxy"
      ;;
    off)
      proxy_off
      printf 'proxy OFF\n'
      ;;
    status|"")
      if [ -n "${https_proxy:-}" ]; then
        printf 'proxy ON  %s\n' "$https_proxy"
      else
        printf 'proxy OFF\n'
      fi
      _seen=""
      for _pp in $(printf '%s\n' "$PROXY_PORTS"); do
        case " $_seen " in *" $_pp "*) continue ;; esac
        _seen="$_seen $_pp"
        if _port_live "$_pp"; then
          printf '  %s: listening\n' "$_pp"
        else
          printf '  %s: closed\n' "$_pp"
        fi
      done
      unset _seen _pp
      ;;
    *)
      printf 'usage: proxy [on [port]|off|status]\n' >&2
      return 1
      ;;
  esac
}

# 启动时：有候选端口在监听就自动开；一个都没有则保持关闭
if _auto_port=$(_pick_port); then
  _proxy_on "$_auto_port"
fi
unset _auto_port
