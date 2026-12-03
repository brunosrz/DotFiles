autoload -Uz compinit && compinit
autoload -Uz colors && colors

setopt autocd
setopt HIST_IGNORE_DUPS
setopt SHARE_HISTORY

HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
HISTSIZE=10000
SAVEHIST=10000

PROMPT='%F{cyan}%n@%m%f:%F{blue}%~%f %# '

[[ -r "$HOME/.termux/aliases" ]] && source "$HOME/.termux/aliases"
