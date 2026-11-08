# Minimal setup for every Zsh. Later login/interactive files can overwrite it.
# Global profiles can reset/reorder PATH, so reapply the shared PATH
# in .zprofile and after interactive toolchain initialization as well.
DOTFILES_DIR_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/repo-path"
if [[ -r "$DOTFILES_DIR_FILE" ]]; then
  IFS= read -r DOTFILES_DIR < "$DOTFILES_DIR_FILE"
else
  DOTFILES_DIR="$HOME/dotfiles"
fi

# A saved path can become stale when a removable drive is renamed or detached.
if [[ ! -d "$DOTFILES_DIR/zsh/config" ]]; then
  DOTFILES_DIR="$HOME/dotfiles"
fi
export DOTFILES_DIR

if [[ -d "$DOTFILES_DIR/zsh/config" ]]; then
  source "$DOTFILES_DIR/zsh/config/env"
  source "$DOTFILES_DIR/zsh/config/path" --initial
fi
