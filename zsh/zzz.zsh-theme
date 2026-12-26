# 隐藏 用户名@主机名 前缀：在 ~/.zshenv 里 export PROMPT_HIDE_USER=1（不要把这个值提交到仓库）
if [ -n "$PROMPT_HIDE_USER" ]; then
  PROMPT=''
else
  PROMPT='%F{green}%n%f@%F{blue}%m '
fi
PROMPT+='%B%F{cyan}%~%f%b '
PROMPT+='$(git_prompt_info)'
PROMPT+='%(#,#,$)%f%b '

RPROMPT='%(?,%F{22}[R-$?],%F{130}[R-$?])%F{59}[%D/%*]%f'

ZSH_THEME_GIT_PROMPT_PREFIX="%B%F{blue}git:(%b%F{red}"
ZSH_THEME_GIT_PROMPT_SUFFIX="%f%b "
ZSH_THEME_GIT_PROMPT_DIRTY="%F{blue})%F{130}✗%f"
ZSH_THEME_GIT_PROMPT_UNTRACKED="%F{cyan}±%f"
ZSH_THEME_GIT_PROMPT_AHEAD="%F{cyan}▴%f"
ZSH_THEME_GIT_PROMPT_BEHIND="%F{magenta}▾%f"
ZSH_THEME_GIT_PROMPT_CLEAN="%F{blue})%F{green}✓%f"
