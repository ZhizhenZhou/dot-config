# 隐藏 用户名@主机名 前缀：在 ~/.zshenv 里 export PROMPT_HIDE_USER=1（不要把这个值提交到仓库）
if [[ -n "${PROMPT_HIDE_USER:-}" ]]; then
  PROMPT=''
else
  PROMPT='%F{green}%n%f@%F{blue}%m '
fi
PROMPT+='%B%F{cyan}%~%f%b '
PROMPT+='$(git_prompt_info)'
PROMPT+='%(#,#,$)%f%b '

RPROMPT='%(?,%F{22}[R-%?],%F{130}[R-%?])%F{59}${_zzz_dur}%f'

ZSH_THEME_GIT_PROMPT_PREFIX="%B%F{blue}git:(%b%F{red}"
ZSH_THEME_GIT_PROMPT_SUFFIX="%f%b "
ZSH_THEME_GIT_PROMPT_DIRTY="%F{blue})%F{130}✗%f"
ZSH_THEME_GIT_PROMPT_UNTRACKED="%F{cyan}±%f"
ZSH_THEME_GIT_PROMPT_AHEAD="%F{cyan}▴%f"
ZSH_THEME_GIT_PROMPT_BEHIND="%F{magenta}▾%f"
ZSH_THEME_GIT_PROMPT_CLEAN="%F{blue})%F{green}✓%f"

# 右侧 RPROMPT 显示上一条命令退出码与耗时（ms / s / m / h）
zmodload zsh/datetime
autoload -Uz add-zsh-hook

typeset -g _zzz_dur=''

_zzz_fmt_dur() {
  local e=$1
  if (( e < 1 )); then
    printf '%.0fms' "$(( e * 1000 ))"
  elif (( e < 60 )); then
    printf '%.1fs' "$e"
  elif (( e < 3600 )); then
    local secs=${e%.*}
    printf '%dm%02ds' "$(( secs / 60 ))" "$(( secs % 60 ))"
  else
    local secs=${e%.*}
    printf '%dh%02dm%02ds' "$(( secs / 3600 ))" "$(( (secs % 3600) / 60 ))" "$(( secs % 60 ))"
  fi
}

_zzz_preexec() {
  _zzz_cmd_start=$EPOCHREALTIME
}

_zzz_precmd() {
  if [[ -z "${_zzz_cmd_start:-}" ]]; then
    typeset -g _zzz_dur=''
    return 0
  fi
  local elapsed=$(( EPOCHREALTIME - _zzz_cmd_start ))
  unset _zzz_cmd_start
  (( elapsed < 0 )) && elapsed=0
  _zzz_dur="[$(_zzz_fmt_dur "$elapsed")]"
}

add-zsh-hook preexec _zzz_preexec
add-zsh-hook precmd _zzz_precmd
