autoload -Uz compinit && compinit
autoload -Uz colors && colors

# Termux ships tmux-256color in its ncurses database, but minimal installs may
# not include xterm-256color. Use the available entry for SSH/tmux sessions.
if [[ -z "${TERM:-}" || "${TERM:-}" == dumb ]]; then
  export TERM=tmux-256color
elif [[ "$TERM" == xterm-256color ]]; then
  export TERM=tmux-256color
fi
export TERMINFO_DIRS="${PREFIX:-/data/data/com.termux/files/usr}/share/terminfo:/usr/share/terminfo"

setopt autocd
setopt HIST_IGNORE_DUPS
setopt SHARE_HISTORY

HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
HISTSIZE=10000
SAVEHIST=10000

PROMPT='%F{cyan}%n@%m%f:%F{blue}%~%f %# '

[[ -r "$HOME/.termux/aliases" ]] && source "$HOME/.termux/aliases"

# Keep the Termux SSH host available after reopening the app. The password and
# authorized keys live under $PREFIX/$HOME and persist across shell sessions;
# only the daemon needs to be started again when Android reclaims the process.
if command -v sshd >/dev/null 2>&1 && ! pgrep -x sshd >/dev/null 2>&1; then
  sshd -p "${TERMINAL_SSH_PORT:-8022}" 2>/dev/null || true
fi
