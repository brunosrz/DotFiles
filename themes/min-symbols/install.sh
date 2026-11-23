#!/usr/bin/env bash
set -euo pipefail

THEME_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
DOTFILES_ROOT=$(cd -- "$THEME_DIR/../.." && pwd -P)
LINK_MODE=0

usage() {
  cat <<'EOF'
Instala Min Symbols para o usuário atual no Arch Linux.

Uso:
  ./install.sh          Copia o tema e as configurações para $HOME.
  ./install.sh --link   Liga os arquivos diretamente a este checkout do DotFiles.
  ./install.sh --help   Mostra esta ajuda.
EOF
}

case "${1:-}" in
  "") ;;
  --link)
    LINK_MODE=1
    ;;
  --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
if (($# > 1)); then
  usage >&2
  exit 2
fi

if [[ ! -r /etc/os-release ]]; then
  printf 'Não foi possível confirmar a distribuição; Min Symbols requer Arch Linux.\n' >&2
  exit 1
fi
# shellcheck disable=SC1091
source /etc/os-release
if [[ "${ID:-}" != arch ]]; then
  printf 'Min Symbols é instalado por este script somente no Arch Linux.\n' >&2
  exit 1
fi

STAMP=$(date +%Y%m%d-%H%M%S)-$$
BACKUP_ROOT="$HOME/.dotfiles-backups/min-symbols/$STAMP"
ICON_ROOT="$HOME/.local/share/icons"
CONFIG_ROOT="$HOME/.config"

backup_existing() {
  local target=$1
  local backup_target relative_target sidecar_backup
  relative_target=${target#"$HOME"/}
  backup_target="$BACKUP_ROOT/$relative_target"
  sidecar_backup="$backup_target.bak"

  mkdir -p "$(dirname -- "$backup_target")"
  if [[ -e "$target.bak" || -L "$target.bak" ]]; then
    mkdir -p "$(dirname -- "$sidecar_backup")"
    mv -- "$target.bak" "$sidecar_backup"
  fi
  cp -a -- "$target" "$target.bak"
  mv -- "$target" "$backup_target"
  printf 'Backup .bak: %s\n' "$target.bak"
  printf 'Backup arquivado: %s\n' "$backup_target"
}

backup_and_install() {
  local source=$1
  local target=$2
  local same=0
  [[ -e "$source" || -L "$source" ]] || {
    printf 'Fonte de tema ausente: %s\n' "$source" >&2
    return 1
  }
  mkdir -p "$(dirname -- "$target")"

  if [[ -L "$target" ]] && [[ "$(readlink -f -- "$target")" == "$(readlink -f -- "$source")" ]]; then
    same=1
  elif [[ -f "$source" && -f "$target" ]] && cmp -s -- "$source" "$target"; then
    same=1
  elif [[ -d "$source" && -d "$target" ]] && diff -qr --no-dereference "$source" "$target" >/dev/null; then
    same=1
  fi
  if ((same)); then
    return 0
  fi

  if [[ -e "$target" || -L "$target" ]]; then
    backup_existing "$target"
  fi
  if ((LINK_MODE)); then
    ln -s -- "$source" "$target"
  elif [[ -d "$source" ]]; then
    cp -a -- "$source" "$target"
  else
    cp -a -- "$source" "$target"
  fi
  printf 'Instalado: %s\n' "$target"
}

backup_and_install "$THEME_DIR/symbols" "$ICON_ROOT/.min-symbols"
backup_and_install "$ICON_ROOT/.min-symbols/linux" "$ICON_ROOT/Symbols"
backup_and_install "$THEME_DIR/arch/gtk-3.0/settings.ini" \
  "$CONFIG_ROOT/gtk-3.0/settings.ini"
backup_and_install "$THEME_DIR/arch/gtk-4.0/settings.ini" \
  "$CONFIG_ROOT/gtk-4.0/settings.ini"
backup_and_install "$THEME_DIR/arch/kdeglobals" "$CONFIG_ROOT/kdeglobals"
backup_and_install "$THEME_DIR/min/kde/MinDark.colors" \
  "$HOME/.local/share/color-schemes/MinDark.colors"

if ! pacman -Qq breeze-icons >/dev/null 2>&1; then
  printf 'Instalando os ícones Breeze usados como fallback...\n'
  if ((EUID == 0)); then
    pacman -S --needed breeze-icons
  elif command -v sudo >/dev/null 2>&1; then
    sudo pacman -S --needed breeze-icons
  else
    printf 'Instale a dependência com: sudo pacman -S --needed breeze-icons\n' >&2
    exit 1
  fi
fi

apply_gsettings() {
  local schema=$1 key=$2 value=$3 old_value backup_file
  command -v gsettings >/dev/null 2>&1 || return 0
  gsettings list-schemas | grep -Fxq -- "$schema" || return 0
  gsettings writable "$schema" "$key" 2>/dev/null | grep -Fxq true || return 0
  old_value=$(gsettings get "$schema" "$key")
  [[ "$old_value" == "$value" ]] && return 0
  backup_file="$BACKUP_ROOT/gsettings/$schema.$key"
  mkdir -p "$(dirname -- "$backup_file")"
  printf '%s\n' "$old_value" >"$backup_file"
  gsettings set "$schema" "$key" "$value"
}

apply_gsettings org.gnome.desktop.interface icon-theme "'Symbols'"
apply_gsettings org.gnome.desktop.interface color-scheme "'prefer-dark'"

if command -v xfconf-query >/dev/null 2>&1; then
  if old_xfce_theme=$(xfconf-query -c xsettings -p /Net/IconThemeName 2>/dev/null); then
    if [[ "$old_xfce_theme" != Symbols ]]; then
      mkdir -p "$BACKUP_ROOT/xfce"
      printf '%s\n' "$old_xfce_theme" >"$BACKUP_ROOT/xfce/icon-theme"
      xfconf-query -c xsettings -p /Net/IconThemeName --set Symbols
    fi
  else
    mkdir -p "$BACKUP_ROOT/xfce"
    printf '%s\n' '(unset)' >"$BACKUP_ROOT/xfce/icon-theme"
    xfconf-query -c xsettings -p /Net/IconThemeName --create --type string --set Symbols
  fi
fi

if command -v ghostty >/dev/null 2>&1; then
  ghostty_config="$CONFIG_ROOT/ghostty/config"
  backup_and_install "$THEME_DIR/min/ghostty/min-dark" \
    "$CONFIG_ROOT/ghostty/themes/min-dark"
  if [[ -f "$ghostty_config" ]] && \
    grep -Eq '^[[:space:]]*theme[[:space:]]*=[[:space:]]*min-dark([[:space:]]*(#.*)?)?$' "$ghostty_config"; then
    :
  else
    mkdir -p "$CONFIG_ROOT/ghostty"
    temp_config=$(mktemp "$CONFIG_ROOT/ghostty/config.XXXXXX")
    if [[ -f "$ghostty_config" ]]; then
      awk '!/^[[:space:]]*theme[[:space:]]*=/' "$ghostty_config" >"$temp_config"
    fi
    printf '\ntheme = min-dark\n' >>"$temp_config"
    if [[ -e "$ghostty_config" || -L "$ghostty_config" ]]; then
      backup_existing "$ghostty_config"
    fi
    mv -- "$temp_config" "$ghostty_config"
    printf 'Tema Min Dark selecionado no Ghostty.\n'
  fi
fi

if command -v niri >/dev/null 2>&1 && command -v noctalia >/dev/null 2>&1; then
  backup_and_install "$THEME_DIR/niri-noctalia/config.toml" \
    "$CONFIG_ROOT/noctalia/config.toml"
  backup_and_install "$THEME_DIR/min/noctalia/MinDark.json" \
    "$CONFIG_ROOT/noctalia/palettes/MinDark.json"
  backup_and_install "$THEME_DIR/niri-noctalia/preferences.toml" \
    "$CONFIG_ROOT/noctalia/preferences.toml"
else
  printf 'Niri/Noctalia não detectados; configurações específicas foram ignoradas.\n'
fi

printf 'Min Symbols instalado e definido como tema padrão para os componentes disponíveis.\n'
if ((LINK_MODE)); then
  printf 'Modo DotFiles: configurações ligadas a %s\n' "$DOTFILES_ROOT"
fi
