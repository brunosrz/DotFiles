autoload -Uz compinit && compinit
autoload -Uz colors && colors

# Terminfo portátil para sessões SSH/tmux iniciadas a partir do Arch Linux.
if [[ -z "${TERM:-}" || "${TERM:-}" == dumb ]]; then
  export TERM=xterm-256color
fi

setopt autocd
setopt HIST_IGNORE_DUPS
setopt SHARE_HISTORY

HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
HISTSIZE=10000
SAVEHIST=10000

PROMPT='%F{cyan}%n@%m%f:%F{blue}%~%f %# '

[[ -r "$HOME/.termux/aliases" ]] && source "$HOME/.termux/aliases"
