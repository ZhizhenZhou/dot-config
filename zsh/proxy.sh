# shellcheck shell=sh
# 终端代理开关（macOS / Linux / WSL 通用）
#
# 启动时自动模式按以下优先级决定是否导出代理环境变量：
#   1. 已有 HTTP_PROXY/HTTPS_PROXY/ALL_PROXY（含小写）→ 原样保留
#   2. 显式配置 PROXY_URL / PROXY_SOCKS_URL / PROXY_HOST
#   3. macOS 系统代理（scutil --proxy，仅 loopback）
#      否则查本机监听表：
#        Linux/WSL: /proc/net/tcp 与 /proc/net/tcp6（state 0A）
#        macOS/其他: lsof -nP -i4TCP -sTCP:LISTEN -Fn
#   4. 都没有 → 保持直连/透明代理
#
# 本机监听表只做被动读取，不建立 TCP 连接、不调用 nc。
# 手动 `proxy on` 在监听表找不到且仅有此路径时，才用带超时和 -n 的 nc 兜底。
#
# 用法：
#   ~/.zshenv:
#     export PROXY_PORTS="<端口1> <端口2>"
#   ~/.bashrc / ~/.zshrc:
#     [ -f <路径>/proxy.sh ] && source <路径>/proxy.sh
#
#   proxy on            自动检测并启用代理（跳过已有 env 优先规则）
#   proxy on <端口>     显式指定本机端口
#   proxy off           清除代理变量
#   proxy status        显示状态与命中来源

PROXY_PORTS="${PROXY_PORTS:-}"

# 非导出的内部状态，仅用于 proxy status 显示来源
_PROXY_SOURCE="${_PROXY_SOURCE:-}"

_proxy_is_valid_port() {
  case "${1:-}" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

_proxy_env_present() {
  [ -n "${HTTP_PROXY:-}${HTTPS_PROXY:-}${ALL_PROXY:-}${http_proxy:-}${https_proxy:-}${all_proxy:-}" ]
}

_proxy_clear_env() {
  unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY no_proxy NO_PROXY
}

_proxy_set_no_proxy() {
  export no_proxy="127.0.0.1,localhost,::1"
  export NO_PROXY="$no_proxy"
}

_proxy_current_url() {
  _PROXY_CURRENT_URL=""
  if [ -n "${https_proxy:-}" ]; then _PROXY_CURRENT_URL=$https_proxy
  elif [ -n "${HTTPS_PROXY:-}" ]; then _PROXY_CURRENT_URL=$HTTPS_PROXY
  elif [ -n "${http_proxy:-}" ]; then _PROXY_CURRENT_URL=$http_proxy
  elif [ -n "${HTTP_PROXY:-}" ]; then _PROXY_CURRENT_URL=$HTTP_PROXY
  elif [ -n "${all_proxy:-}" ]; then _PROXY_CURRENT_URL=$all_proxy
  elif [ -n "${ALL_PROXY:-}" ]; then _PROXY_CURRENT_URL=$ALL_PROXY
  fi
}

# 应用检测结果；没给出任何 URL 时返回 1。
_proxy_apply_result() {
  _par_http=${1:-}
  _par_https=${2:-}
  _par_all=${3:-}
  _par_src=${4:-}
  if [ -z "$_par_http$_par_https$_par_all" ]; then
    return 1
  fi
  if [ -n "$_par_http" ]; then
    export http_proxy="$_par_http" HTTP_PROXY="$_par_http"
  fi
  if [ -n "$_par_https" ]; then
    export https_proxy="$_par_https" HTTPS_PROXY="$_par_https"
  fi
  if [ -n "$_par_all" ]; then
    export all_proxy="$_par_all" ALL_PROXY="$_par_all"
  fi
  _proxy_set_no_proxy
  _PROXY_SOURCE="$_par_src"
  return 0
}

_proxy_first_port() {
  [ -n "${ZSH_VERSION:-}" ] && setopt localoptions shwordsplit
  _pfp_out=""
  for _pfp_p in $PROXY_PORTS; do
    if _proxy_is_valid_port "$_pfp_p"; then
      _pfp_out="$_pfp_p"
      return 0
    fi
  done
  return 1
}

_proxy_is_http_url() {
  case "${1:-}" in
    http://?*|https://?*) ;;
    *) return 1 ;;
  esac
  case "$1" in
    *[[:space:]]*) return 1 ;;
  esac
  return 0
}

_proxy_is_socks_url() {
  case "${1:-}" in
    socks5://?*|socks5h://?*) ;;
    *) return 1 ;;
  esac
  case "$1" in
    *[[:space:]]*) return 1 ;;
  esac
  return 0
}

# 第二层：显式配置。PROXY_URL/PROXY_SOCKS_URL 优先于 PROXY_HOST。
_proxy_apply_explicit() {
  _ex_http=""
  _ex_https=""
  _ex_all=""

  if [ -n "${PROXY_URL:-}" ] && _proxy_is_http_url "$PROXY_URL"; then
    _ex_http="$PROXY_URL"
    _ex_https="$PROXY_URL"
  fi
  if [ -n "${PROXY_SOCKS_URL:-}" ] && _proxy_is_socks_url "$PROXY_SOCKS_URL"; then
    _ex_all="$PROXY_SOCKS_URL"
  fi
  if [ -n "$_ex_http$_ex_https$_ex_all" ]; then
    _proxy_apply_result "$_ex_http" "$_ex_https" "$_ex_all" explicit && return 0
  fi

  # 仅在没有有效 URL 配置时才使用 PROXY_HOST
  [ -n "${PROXY_HOST:-}" ] || return 1
  _ex_value="$PROXY_HOST"
  case "$_ex_value" in
    *:*:*)
      # 裸 IPv6 地址第一版不支持；请用 PROXY_URL 显式配置
      return 1
      ;;
    *:*)
      _ex_host="${_ex_value%:*}"
      _ex_port="${_ex_value##*:}"
      ;;
    *)
      _ex_host="$_ex_value"
      _ex_port=""
      ;;
  esac
  [ -n "$_ex_host" ] || return 1
  case "$_ex_host" in
    *[[:space:]/]*) return 1 ;;
  esac
  if [ -z "$_ex_port" ]; then
    _proxy_first_port || return 1
    _ex_port="$_pfp_out"
  fi
  _proxy_is_valid_port "$_ex_port" || return 1
  _proxy_apply_result "http://$_ex_host:$_ex_port" "http://$_ex_host:$_ex_port" "socks5://$_ex_host:$_ex_port" explicit
}

_proxy_normalize_loopback_host() {
  case "${1:-}" in
    127.0.0.1|localhost)
      _pnlh_host="127.0.0.1"
      return 0
      ;;
  esac
  return 1
}

# 第三层 macOS 快路径：读取系统代理设置，不建立连接。
_proxy_apply_scutil() {
  command -v scutil >/dev/null 2>&1 || return 1
  _sc_out=$(scutil --proxy 2>/dev/null) || return 1

  _sc_he="" _sc_hp="" _sc_hport=""
  _sc_hse="" _sc_hsp="" _sc_hsport=""
  _sc_soe="" _sc_sop="" _sc_sport=""

  while read -r _sc_k _sc_colon _sc_v _sc_rest; do
    [ "$_sc_colon" = ":" ] || continue
    case "$_sc_k" in
      HTTPEnable)  _sc_he=$_sc_v ;;
      HTTPProxy)   _sc_hp=$_sc_v ;;
      HTTPPort)    _sc_hport=$_sc_v ;;
      HTTPSEnable) _sc_hse=$_sc_v ;;
      HTTPSProxy)  _sc_hsp=$_sc_v ;;
      HTTPSPort)   _sc_hsport=$_sc_v ;;
      SOCKSEnable) _sc_soe=$_sc_v ;;
      SOCKSProxy)  _sc_sop=$_sc_v ;;
      SOCKSPort)   _sc_sport=$_sc_v ;;
    esac
  done <<__SCUTIL_EOF__
$_sc_out
__SCUTIL_EOF__

  _sc_http="" _sc_https="" _sc_all=""
  if [ "$_sc_he" = "1" ] && _proxy_normalize_loopback_host "$_sc_hp" && _proxy_is_valid_port "$_sc_hport"; then
    _sc_http="http://$_pnlh_host:$_sc_hport"
  fi
  if [ "$_sc_hse" = "1" ] && _proxy_normalize_loopback_host "$_sc_hsp" && _proxy_is_valid_port "$_sc_hsport"; then
    _sc_https="http://$_pnlh_host:$_sc_hsport"
  fi
  if [ "$_sc_soe" = "1" ] && _proxy_normalize_loopback_host "$_sc_sop" && _proxy_is_valid_port "$_sc_sport"; then
    _sc_all="socks5://$_pnlh_host:$_sc_sport"
  fi

  # 没有任何有效的 scutil loopback 映射时直接失败，避免无意义的监听表扫描
  [ -n "$_sc_http$_sc_https$_sc_all" ] || return 1

  # 手动 proxy on：逐协议校验 scutil 端口存活，避免残留系统代理误导；
  # 同一端口只探测一次（HTTP/HTTPS/SOCKS 通常共用同一端口）。
  if [ "${1:-auto}" = "manual" ]; then
    _sc_table=0
    if _proxy_collect_ports; then
      _sc_table=1
    fi
    _sc_seen=" "
    _sc_dead=" "
    for _sc_u in "$_sc_http" "$_sc_https" "$_sc_all"; do
      [ -n "$_sc_u" ] || continue
      _sc_uport=${_sc_u##*:}
      case "$_sc_seen" in
        *" $_sc_uport "*) continue ;;
      esac
      _sc_seen="$_sc_seen${_sc_uport} "
      _sc_ok=0
      if [ "$_sc_table" = "1" ]; then
        case " $_PROXY_LISTEN_PORTS " in
          *" $_sc_uport "*) _sc_ok=1 ;;
        esac
      fi
      if [ "$_sc_ok" != "1" ] && _proxy_nc_live "$_sc_uport"; then
        _sc_ok=1
      fi
      if [ "$_sc_ok" != "1" ]; then
        _sc_dead="$_sc_dead${_sc_uport} "
      fi
    done
    if [ -n "$_sc_http" ]; then
      case " $_sc_dead " in *" ${_sc_http##*:} "*) _sc_http="" ;; esac
    fi
    if [ -n "$_sc_https" ]; then
      case " $_sc_dead " in *" ${_sc_https##*:} "*) _sc_https="" ;; esac
    fi
    if [ -n "$_sc_all" ]; then
      case " $_sc_dead " in *" ${_sc_all##*:} "*) _sc_all="" ;; esac
    fi
  fi

  _proxy_apply_result "$_sc_http" "$_sc_https" "$_sc_all" scutil
}

# Linux/WSL：一次扫描 /proc/net/tcp 与 tcp6，只收集本机可连的 LISTEN 端口（十进制）。
_proxy_collect_proc() {
  _cp_ports=" "
  _cp_any=0
  _cp_bind6=0
  if [ -r /proc/sys/net/ipv6/bindv6only ]; then
    read -r _cp_bind6 < /proc/sys/net/ipv6/bindv6only || _cp_bind6=0
  fi

  if [ -r /proc/net/tcp ]; then
    _cp_any=1
    while read -r _cp_sl _cp_local _cp_rem _cp_st _cp_rest; do
      case "$_cp_st" in 0A|0a) ;; *) continue ;; esac
      _cp_addr=${_cp_local%%:*}
      _cp_port=${_cp_local##*:}
      case "$_cp_addr" in
        00000000|0100007F) ;;
        *) continue ;;
      esac
      case "$_cp_port" in ''|*[!0-9A-Fa-f]*) continue ;; esac
      _cp_dec=$((0x$_cp_port))
      _cp_ports="${_cp_ports}${_cp_dec} "
    done < /proc/net/tcp
  fi

  if [ "$_cp_bind6" = "0" ] && [ -r /proc/net/tcp6 ]; then
    _cp_any=1
    while read -r _cp_sl _cp_local _cp_rem _cp_st _cp_rest; do
      case "$_cp_st" in 0A|0a) ;; *) continue ;; esac
      _cp_addr=${_cp_local%%:*}
      _cp_port=${_cp_local##*:}
      case "$_cp_addr" in
        00000000000000000000000000000000|\
        0000000000000000FFFF00000100007F|\
        0000000000000000FFFF000000000000) ;;
        *) continue ;;
      esac
      case "$_cp_port" in ''|*[!0-9A-Fa-f]*) continue ;; esac
      _cp_dec=$((0x$_cp_port))
      _cp_ports="${_cp_ports}${_cp_dec} "
    done < /proc/net/tcp6
  fi

  _PROXY_LISTEN_PORTS="$_cp_ports"
  [ "$_cp_any" = "1" ]
}

# macOS/其他 Unix：用 lsof 读监听表。-Fn 仍会带 p/f 行，必须只解析 n* 行。
_proxy_collect_lsof() {
  command -v lsof >/dev/null 2>&1 || return 1
  _cl_out=$(lsof -nP -i4TCP -sTCP:LISTEN -Fn 2>/dev/null)
  _cl_ports=" "
  while IFS= read -r _cl_line; do
    case "$_cl_line" in
      n127.0.0.1:*)
        _cl_name=${_cl_line#n}
        _cl_port=${_cl_name##*:}
        ;;
      n[*]:*)
        _cl_name=${_cl_line#n}
        _cl_port=${_cl_name##*:}
        ;;
      *)
        continue
        ;;
    esac
    case "$_cl_port" in ''|*[!0-9]*) continue ;; esac
    _cl_ports="${_cl_ports}${_cl_port} "
  done <<__LSOF_EOF__
$_cl_out
__LSOF_EOF__
  _PROXY_LISTEN_PORTS="$_cl_ports"
  return 0
}

# 收集本机监听端口：Linux /proc 优先，其次 lsof。
_proxy_collect_ports() {
  if _proxy_collect_proc; then
    _PROXY_LISTEN_TOOL=proc
    return 0
  fi
  if _proxy_collect_lsof; then
    _PROXY_LISTEN_TOOL=lsof
    return 0
  fi
  _PROXY_LISTEN_TOOL=""
  return 1
}

# 仅手动模式兜底：有界的 nc，带 -n 避免 DNS 解析。
_proxy_nc_live() {
  command -v nc >/dev/null 2>&1 || return 1
  case "$(uname -s 2>/dev/null)" in
    Darwin) nc -zn -G 1 127.0.0.1 "$1" >/dev/null 2>&1 ;;
    *)      nc -zn -w 1 127.0.0.1 "$1" >/dev/null 2>&1 ;;
  esac
}

# 在监听表里按 PROXY_PORTS 顺序找候选端口。
# 参数为 auto 时只用监听表；manual 时允许在监听表无结果后用有界 nc 兜底。
_proxy_listen_select() {
  [ -n "${ZSH_VERSION:-}" ] && setopt localoptions shwordsplit
  _pls_mode=${1:-auto}
  [ -n "${PROXY_PORTS:-}" ] || return 1

  if _proxy_collect_ports; then
    for _pls_p in $PROXY_PORTS; do
      _proxy_is_valid_port "$_pls_p" || continue
      case " $_PROXY_LISTEN_PORTS " in
        *" $_pls_p "*)
          _proxy_apply_result "http://127.0.0.1:$_pls_p" "http://127.0.0.1:$_pls_p" "socks5://127.0.0.1:$_pls_p" "$_PROXY_LISTEN_TOOL"
          return 0
          ;;
      esac
    done
  fi

  if [ "$_pls_mode" = "manual" ]; then
    for _pls_p in $PROXY_PORTS; do
      _proxy_is_valid_port "$_pls_p" || continue
      if _proxy_nc_live "$_pls_p"; then
        _proxy_apply_result "http://127.0.0.1:$_pls_p" "http://127.0.0.1:$_pls_p" "socks5://127.0.0.1:$_pls_p" nc
        return 0
      fi
    done
  fi
  return 1
}

_proxy_auto_init() {
  # 第一层：已有 proxy env 原样保留
  if _proxy_env_present; then
    _PROXY_SOURCE="${_PROXY_SOURCE:-external}"
    return 0
  fi
  # 第二层：显式配置
  if _proxy_apply_explicit; then
    return 0
  fi
  # 第三层：macOS 系统代理快路径，否则本机监听表
  if _proxy_apply_scutil; then
    return 0
  fi
  if [ -n "${PROXY_PORTS:-}" ] && _proxy_listen_select auto; then
    return 0
  fi
  # 第四层：保持直连 / 透明代理
  _PROXY_SOURCE="none"
  return 1
}

# 手动覆盖当前 env：跳过第一层（已有 env）。失败时恢复原环境。
_proxy_on() {
  if [ -n "${1:-}" ]; then
    if ! _proxy_is_valid_port "$1"; then
      printf 'proxy: invalid port %s\n' "$1" >&2
      return 1
    fi
    _proxy_clear_env
    _proxy_apply_result "http://127.0.0.1:$1" "http://127.0.0.1:$1" "socks5://127.0.0.1:$1" manual || return 1
    return 0
  fi

  _po_s_http="${http_proxy:-}"
  _po_s_https="${https_proxy:-}"
  _po_s_all="${all_proxy:-}"
  _po_s_HTTP="${HTTP_PROXY:-}"
  _po_s_HTTPS="${HTTPS_PROXY:-}"
  _po_s_ALL="${ALL_PROXY:-}"
  _po_s_no="${no_proxy:-}"
  _po_s_NO="${NO_PROXY:-}"
  _po_s_src="${_PROXY_SOURCE:-}"

  _proxy_clear_env
  if _proxy_apply_explicit; then
    return 0
  fi
  # 手动 proxy on：先校验并采用存活的 macOS 系统代理，再回退到本机监听表
  if _proxy_apply_scutil manual; then
    return 0
  fi
  if _proxy_listen_select manual; then
    return 0
  fi

  # 恢复原环境
  [ -n "$_po_s_http" ]  && export http_proxy="$_po_s_http"
  [ -n "$_po_s_https" ] && export https_proxy="$_po_s_https"
  [ -n "$_po_s_all" ]   && export all_proxy="$_po_s_all"
  [ -n "$_po_s_HTTP" ]  && export HTTP_PROXY="$_po_s_HTTP"
  [ -n "$_po_s_HTTPS" ] && export HTTPS_PROXY="$_po_s_HTTPS"
  [ -n "$_po_s_ALL" ]   && export ALL_PROXY="$_po_s_ALL"
  [ -n "$_po_s_no" ]    && export no_proxy="$_po_s_no"
  [ -n "$_po_s_NO" ]    && export NO_PROXY="$_po_s_NO"
  _PROXY_SOURCE="$_po_s_src"
  printf 'proxy: no available proxy found (set PROXY_URL/PROXY_HOST or start local proxy)\n' >&2
  return 1
}

_proxy_off_impl() {
  _proxy_clear_env
  _PROXY_SOURCE="none"
}

_proxy_status() {
  [ -n "${ZSH_VERSION:-}" ] && setopt localoptions shwordsplit
  _pst_active=""
  if _proxy_env_present; then
    _pst_active=1
  fi
  if [ -z "$_pst_active" ]; then
    printf 'Proxy OFF\n'
    printf 'source: none\n'
  else
    _pst_src="${_PROXY_SOURCE:-}"
    if [ -z "$_pst_src" ] || [ "$_pst_src" = "none" ]; then
      _pst_src="external"
    fi
    _proxy_current_url
    printf 'Proxy ON  %s\n' "$_PROXY_CURRENT_URL"
    printf 'source: %s\n' "$_pst_src"
  fi

  [ -n "${PROXY_PORTS:-}" ] || return 0
  _pst_table=0
  if _proxy_collect_ports; then
    _pst_table=1
  fi
  _pst_seen=" "
  for _pst_p in $PROXY_PORTS; do
    _proxy_is_valid_port "$_pst_p" || continue
    case "$_pst_seen" in
      *" $_pst_p "*) continue ;;
    esac
    _pst_seen="$_pst_seen$_pst_p "
    _pst_live=0
    if [ "$_pst_table" = "1" ]; then
      case " $_PROXY_LISTEN_PORTS " in
        *" $_pst_p "*) _pst_live=1 ;;
      esac
    elif _proxy_nc_live "$_pst_p"; then
      _pst_live=1
    fi
    if [ "$_pst_live" = "1" ]; then
      printf '  %s: listening\n' "$_pst_p"
    else
      printf '  %s: closed\n' "$_pst_p"
    fi
  done
}

# 公开兼容接口
proxy_on() { _proxy_on "$@"; }

proxy_off() { _proxy_off_impl; }

proxy() {
  case "${1:-status}" in
    on)
      shift
      _want="${1:-}"
      if ! _proxy_on "$_want"; then
        return 1
      fi
      if [ -n "$_want" ] && _proxy_collect_ports; then
        case " $_PROXY_LISTEN_PORTS " in
          *" $_want "*) ;;
          *) printf 'warning: 127.0.0.1:%s 当前没有监听\n' "$_want" >&2 ;;
        esac
      fi
      _proxy_current_url
      printf 'Proxy ON  %s\n' "$_PROXY_CURRENT_URL"
      ;;
    off)
      proxy_off
      printf 'Proxy OFF\n'
      ;;
    status|"")
      _proxy_status
      ;;
    *)
      printf 'usage: proxy [on [port]|off|status]\n' >&2
      return 1
      ;;
  esac
}

# 启动时自动初始化
_proxy_auto_init || :

# 清理临时变量
unset _pfp_out _pfp_p _par_http _par_https _par_all _par_src \
  _ex_http _ex_https _ex_all _ex_value _ex_host _ex_port \
  _sc_out _sc_k _sc_colon _sc_v _sc_rest _sc_he _sc_hp _sc_hport \
  _sc_hse _sc_hsp _sc_hsport _sc_soe _sc_sop _sc_sport \
  _sc_http _sc_https _sc_all _pnlh_host _sc_table _sc_seen _sc_dead _sc_u _sc_uport _sc_ok \
  _cp_ports _cp_any _cp_bind6 _cp_sl _cp_local _cp_rem _cp_st _cp_rest _cp_addr _cp_port _cp_dec \
  _cl_out _cl_line _cl_name _cl_port _cl_ports \
  _pls_mode _pls_p _po_s_http _po_s_https _po_s_all \
  _po_s_HTTP _po_s_HTTPS _po_s_ALL _po_s_no _po_s_NO _po_s_src \
  _pst_active _pst_src _pst_table _pst_p _pst_live _pst_seen _want _PROXY_CURRENT_URL 2>/dev/null || :
