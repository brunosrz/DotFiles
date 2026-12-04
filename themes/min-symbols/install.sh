#!/usr/bin/env bash
set -euo pipefail

THEME_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
DOTFILES_ROOT=$(cd -- "$THEME_DIR/../.." && pwd -P)
LINK_MODE=0
NO_NOCTALIA=0
COMPOSITOR=auto

usage() {
  cat <<'EOF'
Instala Min Symbols para o usuário atual no Arch Linux.

Uso:
  ./install.sh          Copia o tema e as configurações para $HOME.
  ./install.sh --link   Liga os arquivos diretamente a este checkout do DotFiles.
  ./install.sh --compositor niri|umbriel  Seleciona o template do compositor.
  ./install.sh --no-noctalia  Instala o tema sem alterar configurações do Noctalia.
  ./install.sh --help   Mostra esta ajuda.
EOF
}

while (($#)); do
  case "$1" in
    --link) LINK_MODE=1 ;;
    --no-noctalia) NO_NOCTALIA=1 ;;
    --compositor)
      (($# >= 2)) || { usage >&2; exit 2; }
      case "$2" in
        niri|umbriel) COMPOSITOR=$2 ;;
        *) usage >&2; exit 2 ;;
      esac
      shift
      ;;
    --help)
      usage
      exit 0
      ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done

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

# NTFS checkouts with core.symlinks=false can turn generated SVG symlinks into
# links whose target is the SVG XML itself.  Materialize those links before
# installing so icon loaders receive real files instead of broken symlinks.
ICON_THEME_SOURCE=$(mktemp -d)
trap 'rm -rf -- "$ICON_THEME_SOURCE"' EXIT
cp -a -- "$THEME_DIR/symbols/linux/." "$ICON_THEME_SOURCE/"
while IFS= read -r -d '' icon_link; do
  icon_target=$(readlink -- "$icon_link")
  if [[ "$icon_target" == '<svg '* || "$icon_target" == '<svg>'* ]]; then
    rm -- "$icon_link"
    printf '%s\n' "$icon_target" >"$icon_link"
  fi
done < <(find "$ICON_THEME_SOURCE" -type l -print0)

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

backup_and_copy() {
  local source=$1
  local target=$2
  [[ -f "$source" ]] || {
    printf 'Fonte de tema ausente: %s\n' "$source" >&2
    return 1
  }
  mkdir -p "$(dirname -- "$target")"
  if [[ -f "$target" && ! -L "$target" ]] && cmp -s -- "$source" "$target"; then
    return 0
  fi
  if [[ -e "$target" || -L "$target" ]]; then
    backup_existing "$target"
  fi
  cp -a -- "$source" "$target"
  printf 'Instalado (cópia local editável): %s\n' "$target"
}

backup_and_install "$THEME_DIR/symbols" "$ICON_ROOT/.min-symbols"
backup_and_install "$ICON_THEME_SOURCE" "$ICON_ROOT/Symbols"
backup_and_install "$THEME_DIR/arch/gtk-3.0/settings.ini" \
  "$CONFIG_ROOT/gtk-3.0/settings.ini"
backup_and_install "$THEME_DIR/arch/gtk-4.0/settings.ini" \
  "$CONFIG_ROOT/gtk-4.0/settings.ini"
if ((NO_NOCTALIA)); then
  backup_and_install "$THEME_DIR/arch/kdeglobals-min-dark" "$CONFIG_ROOT/kdeglobals"
else
  backup_and_install "$THEME_DIR/arch/kdeglobals" "$CONFIG_ROOT/kdeglobals"
fi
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
    if [[ -L "$ghostty_config" ]]; then
      resolved_config=$(readlink -f -- "$ghostty_config")
      if [[ -n "$resolved_config" && -f "$resolved_config" ]]; then
        if [[ -e "$ghostty_config.bak" || -L "$ghostty_config.bak" ]]; then
          archived_backup="$BACKUP_ROOT/${ghostty_config#"$HOME"/}.bak"
          mkdir -p "$(dirname -- "$archived_backup")"
          mv -- "$ghostty_config.bak" "$archived_backup"
        fi
        cp -L -- "$ghostty_config" "$ghostty_config.bak"
        cat -- "$temp_config" >"$ghostty_config"
      else
        printf 'Link Ghostty inválido; não foi possível atualizar: %s\n' \
          "$ghostty_config" >&2
        rm -f -- "$temp_config"
        exit 1
      fi
      rm -f -- "$temp_config"
    elif [[ -e "$ghostty_config" ]]; then
      backup_existing "$ghostty_config"
      mv -- "$temp_config" "$ghostty_config"
    else
      mv -- "$temp_config" "$ghostty_config"
    fi
    printf 'Min Dark selecionado como tema seguro do Ghostty.\n'
  fi
fi

if ((NO_NOCTALIA)); then
  qt6ct_config="$CONFIG_ROOT/qt6ct/qt6ct.conf"
  mkdir -p "$(dirname -- "$qt6ct_config")" "$CONFIG_ROOT/qt6ct/colors"
  qt6ct_tmp=$(mktemp "$(dirname -- "$qt6ct_config")/qt6ct.conf.XXXXXX")
  python3 - "$THEME_DIR/arch/qt6ct/qt6ct-min-dark.conf" "$qt6ct_tmp" <<'PY'
import os
import sys
from pathlib import Path

source, destination = map(Path, sys.argv[1:])
destination.write_text(source.read_text().replace("@HOME@", os.environ["HOME"]))
PY
  backup_and_copy "$qt6ct_tmp" "$qt6ct_config"
  rm -f -- "$qt6ct_tmp"
fi

if (( ! NO_NOCTALIA )) && command -v noctalia >/dev/null 2>&1; then
  template_config="$THEME_DIR/min/noctalia/min-symbols.toml"
  if [[ "$COMPOSITOR" == niri ]] || \
    { [[ "$COMPOSITOR" == auto ]] && command -v niri >/dev/null 2>&1; }; then
    template_config="$THEME_DIR/niri-noctalia/min-symbols.toml"
  fi
  backup_and_install "$template_config" \
    "$CONFIG_ROOT/noctalia/min-symbols.toml"
  backup_and_install "$THEME_DIR/min/noctalia/MinDark.json" \
    "$CONFIG_ROOT/noctalia/palettes/MinDark.json"

  qt6ct_config="$CONFIG_ROOT/qt6ct/qt6ct.conf"
  mkdir -p "$(dirname -- "$qt6ct_config")" "$CONFIG_ROOT/qt6ct/colors"
  qt6ct_tmp=$(mktemp "$(dirname -- "$qt6ct_config")/qt6ct.conf.XXXXXX")
  python3 - "$THEME_DIR/arch/qt6ct/qt6ct.conf" "$qt6ct_tmp" <<'PY'
import os
import sys
from pathlib import Path

source, destination = map(Path, sys.argv[1:])
text = source.read_text().replace("@HOME@", os.environ["HOME"])
destination.write_text(text)
PY
  backup_and_copy "$qt6ct_tmp" "$qt6ct_config"
  rm -f -- "$qt6ct_tmp"

  if command -v kwriteconfig6 >/dev/null 2>&1; then
    dolphin_config="$CONFIG_ROOT/dolphinrc"
    dolphin_scheme=$(kreadconfig6 --file "$dolphin_config" \
      --group UiSettings --key ColorScheme 2>/dev/null || true)
    if [[ "$dolphin_scheme" != noctalia ]]; then
      if [[ -e "$dolphin_config" || -L "$dolphin_config" ]]; then
        dolphin_backup="$dolphin_config.bak"
        if [[ -e "$dolphin_backup" || -L "$dolphin_backup" ]]; then
          archived_backup="$BACKUP_ROOT/${dolphin_config#"$HOME"/}.bak"
          mkdir -p "$(dirname -- "$archived_backup")"
          mv -- "$dolphin_backup" "$archived_backup"
        fi
        cp -L -- "$dolphin_config" "$dolphin_backup"
      fi
      kwriteconfig6 --file "$dolphin_config" --group UiSettings \
        --key ColorScheme noctalia --notify
      printf 'Esquema do Dolphin sincronizado com Noctalia.\n'
    fi
  fi

  if [[ "$COMPOSITOR" == niri ]] || \
    { [[ "$COMPOSITOR" == auto ]] && command -v niri >/dev/null 2>&1; }; then
    generated_niri_theme="$CONFIG_ROOT/niri/noctalia.kdl"
    if [[ -L "$generated_niri_theme" ]]; then
      backup_existing "$generated_niri_theme"
      cp -a -- "$DOTFILES_ROOT/desktop/niri/noctalia.kdl" "$generated_niri_theme"
      printf 'Fallback local do tema Niri preparado para o template Noctalia.\n'
    elif [[ ! -e "$generated_niri_theme" && ! -L "$generated_niri_theme" ]]; then
      mkdir -p "$(dirname -- "$generated_niri_theme")"
      cp -a -- "$DOTFILES_ROOT/desktop/niri/noctalia.kdl" "$generated_niri_theme"
      printf 'Fallback local do tema Niri preparado para o template Noctalia.\n'
    fi
  fi

  settings_home="${NOCTALIA_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/noctalia}"
  settings_file="$settings_home/settings.toml"
  if [[ -f "$settings_file" ]]; then
    settings_tmp=$(mktemp "$settings_home/settings.toml.XXXXXX")
    python3 - "$settings_file" "$settings_tmp" "$template_config" <<'PY'
import re
import sys
import tomllib
from pathlib import Path

source, destination, template_config = sys.argv[1:]
text = Path(source).read_text()
tomllib.loads(text)
theme_config = tomllib.loads(Path(template_config).read_text())["theme"]
sections = {
    "theme": {
        "source": theme_config["source"],
        "custom_palette": theme_config["custom_palette"],
        "mode": theme_config["mode"],
        "pure_black_dark": theme_config["pure_black_dark"],
        "sync_color_scheme": theme_config["sync_color_scheme"],
        "terminal_colors": theme_config["terminal_colors"],
    },
    "theme.templates": {
        "enable_builtin_templates": True,
        "builtin_ids": theme_config["templates"]["builtin_ids"],
    },
}

def render_value(value):
    if isinstance(value, bool):
        return str(value).lower()
    if isinstance(value, str):
        return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'
    if isinstance(value, list):
        return "[ " + ", ".join(render_value(item) for item in value) + " ]"
    raise TypeError(f"Unsupported TOML value: {value!r}")

lines = text.splitlines()
result = []
seen = set()
active_section = None
skip_value = False
for line in lines:
    section_match = re.match(r"^\s*\[([^]]+)\]\s*(?:#.*)?$", line)
    if section_match:
        active_section = section_match.group(1)
        skip_value = False
        result.append(line)
        if active_section in sections:
            seen.add(active_section)
            result.extend(
                f"{key} = {render_value(value)}"
                for key, value in sections[active_section].items()
            )
        continue
    if active_section in sections:
        key_match = re.match(r"^\s*([A-Za-z0-9_-]+)\s*=", line)
        if skip_value:
            if "]" in line:
                skip_value = False
            continue
        if key_match and key_match.group(1) in sections[active_section]:
            if "[" in line and "]" not in line:
                skip_value = True
            continue
    result.append(line)

missing_sections = [section for section in sections if section not in seen]
if "theme" in missing_sections and "theme.templates" in seen:
    insert_at = next(
        index for index, line in enumerate(result)
        if re.match(r"^\s*\[theme\.templates\]", line)
    )
    theme_block = ["[theme]"] + [
        f"{key} = {render_value(value)}"
        for key, value in sections["theme"].items()
    ] + [""]
    result[insert_at:insert_at] = theme_block
    missing_sections.remove("theme")
for section in missing_sections:
    if result and result[-1].strip():
        result.append("")
    result.append(f"[{section}]")
    result.extend(
        f"{key} = {render_value(value)}"
        for key, value in sections[section].items()
    )
Path(destination).write_text("\n".join(result) + "\n")
tomllib.loads(Path(destination).read_text())
PY
    if ! cmp -s -- "$settings_file" "$settings_tmp"; then
      backup_existing "$settings_file"
      mv -- "$settings_tmp" "$settings_file"
      printf 'Templates Noctalia habilitados no estado ativo, com backup .bak.\n'
    else
      rm -f -- "$settings_tmp"
    fi
  fi

  if [[ "$COMPOSITOR" == niri ]] || \
    { [[ "$COMPOSITOR" == auto ]] && command -v niri >/dev/null 2>&1; }; then
    printf 'Paleta MinDark e templates Noctalia habilitados para Niri, GTK, Qt/KDE e Ghostty.\n'
  else
    printf 'Paleta MinDark e templates Noctalia habilitados para GTK, Qt/KDE e Ghostty.\n'
  fi
else
  if ((NO_NOCTALIA)); then
    printf 'Configurações Noctalia ignoradas conforme a opção do instalador.\n'
  else
    printf 'Noctalia não detectado; templates dinâmicos foram ignorados.\n'
  fi
fi

printf 'Min Symbols instalado e definido como tema padrão para os componentes disponíveis.\n'
if ((LINK_MODE)); then
  printf 'Modo DotFiles: configurações ligadas a %s\n' "$DOTFILES_ROOT"
fi
