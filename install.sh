#!/usr/bin/env bash

set -Eeuo pipefail

# Never install user dotfiles as root.
if (( EUID == 0 )); then
  printf '%s\n' \
    'Erro: execute este instalador sem sudo (./install.sh).' \
    'O próprio script solicitará sudo quando necessário.' >&2
  exit 1
fi

SOURCE_REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
REPO_DIR="$HOME/dotfiles"
BACKUP_DIR="$HOME/.dotfiles-backups/$(date '+%Y%m%d-%H%M%S')"

if [[ ! -d "$SOURCE_REPO_DIR/scripts/lib" ]]; then
  printf 'Erro: estrutura do repositório inválida: %s\n' "$SOURCE_REPO_DIR" >&2
  exit 1
fi

# Keep the active checkout on the home filesystem so removable drives do not
# become the target of shell and application configuration symlinks.
if [[ "$SOURCE_REPO_DIR" != "$REPO_DIR" || -L "$REPO_DIR" ]]; then
  printf 'Copiando dotfiles para %s...\n' "$REPO_DIR"
  staging_dir=$(mktemp -d "$HOME/.dotfiles-copy.XXXXXX")

  if command -v rsync >/dev/null 2>&1; then
    if ! rsync -a --exclude='/.venv/' \
      --exclude='/.env' --exclude='/.env.*' \
      "$SOURCE_REPO_DIR/" "$staging_dir/"; then
      rm -rf -- "$staging_dir"
      printf 'Erro: não foi possível copiar o repositório para %s.\n' "$REPO_DIR" >&2
      exit 1
    fi
  elif ! tar -C "$SOURCE_REPO_DIR" \
    --exclude='./.venv' --exclude='./.env' --exclude='./.env.*' \
    -cf - . | tar -C "$staging_dir" -xf -; then
    rm -rf -- "$staging_dir"
    printf 'Erro: não foi possível copiar o repositório para %s.\n' "$REPO_DIR" >&2
    exit 1
  fi

  if [[ -e "$REPO_DIR" || -L "$REPO_DIR" ]]; then
    backup_repo="$BACKUP_DIR/dotfiles"
    mkdir -p "$BACKUP_DIR"
    mv -- "$REPO_DIR" "$backup_repo"
    printf 'Cópia anterior preservada em %s\n' "$backup_repo"
  fi

  if ! mv -- "$staging_dir" "$REPO_DIR"; then
    rm -rf -- "$staging_dir"
    printf 'Erro: não foi possível ativar a cópia em %s.\n' "$REPO_DIR" >&2
    exit 1
  fi

  printf 'Dotfiles agora será configurado a partir de %s.\n' "$REPO_DIR"
fi

readonly SOURCE_REPO_DIR REPO_DIR BACKUP_DIR

# Normalize Windows line endings.
find "$REPO_DIR/scripts" -type f \( -name "*.sh" -o -name "*.bash" \) \
  -exec sed -i 's/\r$//' {} + 2>/dev/null || true

sed -i 's/\r$//' "$REPO_DIR/install.sh"

# shellcheck source=scripts/lib/install-platform.sh
source "$REPO_DIR/scripts/lib/install-platform.sh"

# shellcheck source=scripts/lib/install-python.sh
source "$REPO_DIR/scripts/lib/install-python.sh"

python_failure=""

export BUN_INSTALL="$HOME/.bun"
export PNPM_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/pnpm"
export GOPATH="${GOPATH:-$HOME/go}"
export PATH="$HOME/.local/share/go/bin:$GOPATH/bin:$HOME/.cargo/bin:$REPO_DIR/scripts:$BUN_INSTALL/bin:$PNPM_HOME:$HOME/.local/bin:$HOME/.pyenv/bin:$HOME/.pyenv/shims:$HOME/.local/share/flatpak/exports/bin:$PATH"
export PAGER="${PAGER:-less -FRX}"

add_install_path() {
  local directory

  for directory in "$@"; do
    [[ -d "$directory" ]] || continue

    case ":$PATH:" in
      *":$directory:"*) ;;
      *) PATH="$directory:$PATH" ;;
    esac
  done

  export PATH
  hash -r
}

run_install_job() {
  local label=$1 status
  shift

  if declare -F sudo >/dev/null 2>&1; then
    export -f sudo
  fi
  if declare -F run_install_privileged >/dev/null 2>&1; then
    export -f run_install_privileged
  fi
  if "$@"; then
    return 0
  else
    status=$?
  fi

  logerror "Job de instalação '$label' falhou (código $status)."
  return "$status"
}

loginfo() {
  local blue='\033[1;34m'
  local reset='\033[0m'
  printf "🔵 ${blue}%s${reset}\n" "$1"
}

logsuccess() {
  local green='\033[1;32m'
  local reset='\033[0m'
  printf "🟢 ${green}%s${reset}\n" "$1"
}

logerror() {
  local red='\033[1;31m'
  local reset='\033[0m'
  printf "🔴 ${red}%s${reset}\n" "$1" >&2
}

# shellcheck disable=SC2154 # exit_status is assigned inside this EXIT trap.
trap '
  exit_status=$?
  if (( BASH_SUBSHELL == 0 && exit_status != 0 )); then
    logerror "Installation incomplete (exit $exit_status)."
    if [[ -n "${python_failure:-}" ]]; then
      logerror "$python_failure"
    fi
  fi
' EXIT

run_remote_script() {
  local shell_path=$1
  local url=$2
  shift 2
  local job_label="Run remote installer ${url##*/}"

  # shellcheck disable=SC2016 # The code is evaluated by the child Bash.
  run_install_job "$job_label" bash -c '
    set -Eeuo pipefail
    shell_path=$1
    url=$2
    shift 2
    script_path=$(mktemp) || exit $?
    trap '\''rm -f "$script_path"'\'' EXIT
    curl -fsSL "$url" -o "$script_path" || exit $?
    sed -i "s/\\r$//" "$script_path"
    "$shell_path" "$script_path" "$@"
  ' dotfiles-remote-installer "$shell_path" "$url" "$@"
}

load_brew() {
  local brew_path

  if command -v brew >/dev/null 2>&1; then
    brew_path=$(command -v brew)
  elif [[ -x /home/linuxbrew/.linuxbrew/bin/brew ]]; then
    brew_path=/home/linuxbrew/.linuxbrew/bin/brew
  else
    return 1
  fi

  eval "$("$brew_path" shellenv)"
  export HOMEBREW_NO_AUTO_UPDATE=1

  if [[ "${OP_SYSTEM:-}" == lfs ]]; then
    export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
  fi
}

install_homebrew() {
  if load_brew; then
    return 0
  fi

  loginfo "Homebrew não encontrado. Instalando..."

  run_remote_script /bin/bash \
    https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh

  load_brew
}

backup_and_link() {
  local source=$1
  local target=$2

  mkdir -p "$(dirname "$target")"

  if [[ -L "$target" && "$(readlink "$target")" == "$source" ]]; then
    return 0
  fi

  if [[ -e "$target" || -L "$target" ]]; then
    local relative_target=${target#"$HOME"/}
    local backup_target="$BACKUP_DIR/$relative_target"
    local sidecar_backup="$target.bak"
    local archived_sidecar="$backup_target.bak"

    mkdir -p "$(dirname "$backup_target")"
    if [[ -e "$sidecar_backup" || -L "$sidecar_backup" ]]; then
      mkdir -p "$(dirname "$archived_sidecar")"
      mv -- "$sidecar_backup" "$archived_sidecar"
    fi
    cp -a -- "$target" "$sidecar_backup"
    loginfo "Backup .bak criado: $sidecar_backup"
    mv "$target" "$backup_target"

    loginfo "Backup criado: $backup_target"
  fi

  ln -s "$source" "$target"
}


configure_default_desktop_apps() {
  local code_desktop="" vlc_desktop="" image_desktop="" dolphin_desktop="" ghostty_desktop=""
  local figcraft_desktop="" figcraft_desktop_file=""
  local app_dir desktop_file desktop_id mime_type user_applications_dir user_desktop_file
  local temp_desktop_file backup_target
  local mime_data_dir mime_package_dir
  local temp_file extension
  local -a code_extensions=(
    txt text md mdx rst adoc org csv tsv log conf cfg ini env webmanifest
    py pyw pyi pyx pxd pxi js jsx mjs cjs cts tsx json json5 jsonc map ipynb
    yaml yml toml xml xsd xsl xslt html htm css scss sass less styl sh bash zsh fish
    ps1 psm1 bat cmd go rs c h cc cpp cxx hpp hxx hh swift m mm java kt kts
    scala sc sql graphql graphqls gql proto svelte vue astro php phtml rb rake gemspec
    pl pm lua r R jl ex exs heex eex erl hrl hs lhs clj cljs cljc edn fs fsx
    vb cs csx dart nim zig nix tf tfvars hcl make cmake gradle properties lock
    dockerfile containerfile diff patch tex typ typst vim elisp lisp scm
  )
  local -a application_dirs=(
    "${XDG_DATA_HOME:-$HOME/.local/share}/applications"
    "${XDG_DATA_HOME:-$HOME/.local/share}/flatpak/exports/share/applications"
    /usr/local/share/applications
    /usr/share/applications
    /var/lib/flatpak/exports/share/applications
  )
  local -a figcraft_application_dirs=(
    /usr/share/applications
    /usr/local/share/applications
    /var/lib/flatpak/exports/share/applications
    "${XDG_DATA_HOME:-$HOME/.local/share}/flatpak/exports/share/applications"
    "${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  )
  local -a code_candidates=(
    com.microsoft.VSCode.desktop
    code.desktop
    com.visualstudio.code.desktop
  )
  local -a dolphin_candidates=(org.kde.dolphin.desktop dolphin.desktop)
  local -a ghostty_candidates=(com.mitchellh.ghostty.desktop ghostty.desktop)
  local -a vlc_candidates=(vlc.desktop org.videolan.VLC.desktop)
  local -a image_candidates=(org.kde.gwenview.desktop gwenview.desktop org.gnome.Loupe.desktop loupe.desktop imv.desktop)
  local -a figcraft_candidates=(ai.storyteller.figcraft.desktop)

  if ! command -v xdg-mime >/dev/null 2>&1; then
    loginfo "xdg-mime indisponível; pulando aplicativos padrão."
    return 0
  fi

  for desktop_id in "${dolphin_candidates[@]}"; do
    for app_dir in "${application_dirs[@]}"; do
      desktop_file="$app_dir/$desktop_id"
      if [[ -f "$desktop_file" ]]; then
        dolphin_desktop=$desktop_id
        break 2
      fi
    done
  done

  for desktop_id in "${ghostty_candidates[@]}"; do
    for app_dir in "${application_dirs[@]}"; do
      desktop_file="$app_dir/$desktop_id"
      if [[ -f "$desktop_file" ]]; then
        ghostty_desktop=$desktop_id
        break 2
      fi
    done
  done

  # .ts and .mts are shared by TypeScript source and MPEG transport video.
  # Register equal-weight text globs so MIME sniffing can distinguish source
  # text from real transport streams instead of treating every .mts as video.
  mime_data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/mime"
  mime_package_dir="$mime_data_dir/packages"
  mkdir -p "$mime_package_dir"
  backup_and_link \
    "$REPO_DIR/desktop/mime/packages/dotfiles-file-formats.xml" \
    "$mime_package_dir/dotfiles-file-formats.xml"
  if command -v update-mime-database >/dev/null 2>&1; then
    if ! update-mime-database "$mime_data_dir"; then
      loginfo "Não foi possível atualizar o banco MIME do usuário."
    fi
  fi

  if [[ -n "$dolphin_desktop" ]]; then
    for mime_type in inode/directory application/x-directory x-scheme-handler/file; do
      xdg-mime default "$dolphin_desktop" "$mime_type" >/dev/null 2>&1 || true
    done
    logsuccess "Dolphin será o explorador padrão para pastas e arquivos locais."
  else
    loginfo "Dolphin não encontrado; mantendo o explorador atual."
  fi

  if [[ -n "$ghostty_desktop" ]]; then
    xdg-mime default "$ghostty_desktop" x-scheme-handler/terminal >/dev/null 2>&1 || true
    logsuccess "Ghostty será o terminal padrão para associações XDG."
  else
    loginfo "Ghostty não encontrado; mantendo o terminal atual."
  fi

  for desktop_id in "${code_candidates[@]}"; do
    for app_dir in "${application_dirs[@]}"; do
      desktop_file="$app_dir/$desktop_id"
      if [[ -f "$desktop_file" ]]; then
        code_desktop=$desktop_id
        break 2
      fi
    done
  done

  for desktop_id in "${vlc_candidates[@]}"; do
    for app_dir in "${application_dirs[@]}"; do
      desktop_file="$app_dir/$desktop_id"
      if [[ -f "$desktop_file" ]]; then
        vlc_desktop=$desktop_id
        break 2
      fi
    done
  done

  for desktop_id in "${image_candidates[@]}"; do
    for app_dir in "${application_dirs[@]}"; do
      desktop_file="$app_dir/$desktop_id"
      if [[ -f "$desktop_file" ]]; then
        image_desktop=$desktop_id
        break 2
      fi
    done
  done

  for desktop_id in "${figcraft_candidates[@]}"; do
    for app_dir in "${figcraft_application_dirs[@]}"; do
      desktop_file="$app_dir/$desktop_id"
      if [[ -f "$desktop_file" ]]; then
        figcraft_desktop=$desktop_id
        figcraft_desktop_file=$desktop_file
        break 2
      fi
    done
  done

  if [[ -n "$code_desktop" ]]; then
    loginfo "Definindo VS Code como padrão para formatos de texto e código..."
    xdg-mime default "$code_desktop" text/x-dotfiles-source-code >/dev/null 2>&1 || true
    if [[ -r /usr/share/mime/types ]]; then
      while IFS= read -r mime_type; do
        [[ "$mime_type" == text/* ]] || continue
        xdg-mime default "$code_desktop" "$mime_type" >/dev/null 2>&1 || true
      done < /usr/share/mime/types
    fi

    # Resolve extensions too: several source formats are registered as
    # application/* or have MIME names that vary between distro releases.
    for extension in "${code_extensions[@]}"; do
      temp_file=$(mktemp --suffix=".$extension") || continue
      mime_type=$(xdg-mime query filetype "$temp_file" 2>/dev/null || true)
      rm -f -- "$temp_file"
      if [[ -n "$mime_type" ]]; then
        case "$mime_type" in
          image/*|audio/*|video/*) continue ;;
        esac
        xdg-mime default "$code_desktop" "$mime_type" >/dev/null 2>&1 || true
      fi
    done
    logsuccess "VS Code será o padrão para texto e código."
  else
    loginfo "VS Code não encontrado; mantendo o padrão atual para texto e código."
  fi

  if [[ -n "$vlc_desktop" ]]; then
    loginfo "Definindo VLC como padrão para áudio e vídeo..."
    if [[ -r /usr/share/mime/types ]]; then
      while IFS= read -r mime_type; do
        case "$mime_type" in
          audio/*|video/*)
            xdg-mime default "$vlc_desktop" "$mime_type" >/dev/null 2>&1 || true
            ;;
        esac
      done < /usr/share/mime/types
    fi
    logsuccess "VLC será o padrão para áudio e vídeo."
  else
    loginfo "VLC não encontrado; mantendo o padrão atual para mídia."
  fi

  if [[ -n "$image_desktop" ]]; then
    loginfo "Definindo o visualizador de imagens padrão..."
    if [[ -r /usr/share/mime/types ]]; then
      while IFS= read -r mime_type; do
        [[ "$mime_type" == image/* ]] || continue
        xdg-mime default "$image_desktop" "$mime_type" >/dev/null 2>&1 || true
      done < /usr/share/mime/types
    fi
    logsuccess "Imagens serão abertas por $image_desktop, não pelo VLC."
  else
    loginfo "Nenhum visualizador de imagens encontrado; mantendo o padrão atual para imagens."
  fi

  if [[ -n "$figcraft_desktop" ]] && command -v desktop-file-edit >/dev/null 2>&1; then
    user_applications_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
    user_desktop_file="$user_applications_dir/$figcraft_desktop"
    mkdir -p "$user_applications_dir"
    temp_desktop_file=$(mktemp --suffix=.desktop \
      "$user_applications_dir/.figcraft-desktop.XXXXXX")
    cp -- "$figcraft_desktop_file" "$temp_desktop_file"
    desktop-file-edit \
      --add-mime-type=application/x-figma \
      --set-key=X-Dotfiles-FigCraft-Mime --set-value=true \
      "$temp_desktop_file"

    if [[ ( -e "$user_desktop_file" || -L "$user_desktop_file" ) ]] &&
      ! grep -Fqx 'X-Dotfiles-FigCraft-Mime=true' "$user_desktop_file"; then
      backup_target="$BACKUP_DIR/local-applications/$figcraft_desktop"
      mkdir -p "$(dirname "$backup_target")"
      mv -- "$user_desktop_file" "$backup_target"
      loginfo "Backup criado: $backup_target"
    fi

    mv -f -- "$temp_desktop_file" "$user_desktop_file"
    if command -v update-desktop-database >/dev/null 2>&1; then
      update-desktop-database "$user_applications_dir" >/dev/null 2>&1 || true
    fi
    xdg-mime default "$figcraft_desktop" application/x-figma >/dev/null 2>&1 || true
    logsuccess "Arquivos .fig do Figma associados ao FigCraft."
  else
    loginfo "FigCraft não encontrado; mantendo o padrão atual para .fig."
  fi
}

confirm_installation() {
  if [[ "${OM_INSTALL_ASSUME_YES:-0}" == "1" ]]; then
    return 0
  fi

  printf '%s\n' \
    "Este instalador altera pacotes do sistema e substitui configurações." \
    "Configurações existentes serão salvas em ~/.dotfiles-backups/."

  read -r -p "Digite INSTALL para continuar: " confirmation

  if [[ "$confirmation" != "INSTALL" ]]; then
    loginfo "Instalação cancelada."
    exit 0
  fi
}

OP_SYSTEM=""

case "$(uname -s)" in
  Linux)
    if [[ ! -r /etc/os-release ]]; then
      logerror "Não foi possível identificar a distribuição Linux."
      exit 1
    fi

    # shellcheck disable=SC1091
    . /etc/os-release

    ostree=0
    [[ ! -e /run/ostree-booted ]] || ostree=1

    if ! OP_SYSTEM=$(detect_install_platform Linux "${ID:-}" "$ostree"); then
      logerror "Distribuição Linux não suportada: ${PRETTY_NAME:-desconhecida}"
      exit 1
    fi

    logsuccess "Sistema detectado: ${PRETTY_NAME:-Linux}"
    ;;

  *)
    logerror "Sistema não suportado."
    exit 1
    ;;
esac

ARCH_DESKTOP_CHOICE=keep
LOCAL_AI_CHOICE=none
select_arch_desktop() {
  local choice=${OM_INSTALL_ARCH_DESKTOP:-}
  [[ "$OP_SYSTEM" == arch ]] || return 0

  if [[ -z "$choice" && "${OM_INSTALL_ASSUME_YES:-0}" != 1 && -t 0 ]]; then
    printf '\n%s\n' \
      'Escolha o gerenciador de janelas para esta instalação:' \
      '  1) Niri + Noctalia' \
      '  2) Umbriel + Noctalia' \
      '  3) Manter a sessão atual (não instalar nem configurar Niri, Umbriel ou Noctalia; padrão)'
    read -r -p 'Opção [manter]: ' choice
  fi

  case "${choice,,}" in
    1|niri) ARCH_DESKTOP_CHOICE=niri ;;
    2|umbriel) ARCH_DESKTOP_CHOICE=umbriel ;;
    3|keep|*) ARCH_DESKTOP_CHOICE=keep ;;
  esac

  case "$ARCH_DESKTOP_CHOICE" in
    niri) loginfo "Sessão selecionada: Niri + Noctalia." ;;
    umbriel) loginfo "Sessão selecionada: Umbriel + Noctalia." ;;
    keep) loginfo "Sessão atual preservada; pulando Niri, Umbriel e Noctalia." ;;
  esac
}

select_arch_desktop

select_local_ai() {
  local choice=${OM_INSTALL_LOCAL_AI:-}
  if [[ -z "$choice" && "${OM_INSTALL_ASSUME_YES:-0}" != 1 && -t 0 ]]; then
    printf '\n%s\n' \
      'Configurar servidor local de IA com llama.cpp?' \
      '  1) Sim: instalar llama.cpp e preparar ~/ai' \
      '  2) Não: prosseguir sem configurar IA local (padrão)'
    read -r -p 'Opção [não]: ' choice
  fi
  case "${choice,,}" in
    1|sim|yes|true) LOCAL_AI_CHOICE=configure; loginfo 'IA local selecionada: llama.cpp.' ;;
    *) LOCAL_AI_CHOICE=none; loginfo 'IA local não selecionada; nenhuma configuração de llama.cpp será aplicada.' ;;
  esac
}

select_local_ai

if [[ "$OP_SYSTEM" == nixos ]]; then
  add_install_path \
    "$HOME/.nix-profile/bin" \
    "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profile/bin" \
    "/etc/profiles/per-user/$(id -un)/bin" \
    /run/current-system/sw/bin
fi

# Build the inventory once, before package installation, and reuse it during
# final verification. This makes the initial report match the actual toolchain.
required_commands=(
  git gh zsh tmux python3 fastfetch fd fzf bat shellcheck ffmpeg unzip
)
if [[ "$OP_SYSTEM" != lfs ]]; then
  required_commands+=(vlc)
fi
if [[ "$(install_package_manager "$OP_SYSTEM")" == apt ]]; then
  required_commands+=(nethogs sensors-detect podman podman-compose xfreerdp3 protoc rsvg-convert)
  case "$OP_SYSTEM:${VERSION_ID:-}:$(dpkg --print-architecture)" in
    pop:*:amd64|pop:*:arm64|ubuntu:24.04:amd64|ubuntu:24.04:arm64|ubuntu:26.04:amd64|ubuntu:26.04:arm64|debian:13:amd64|debian:13:arm64)
      required_commands+=(chatgpt)
      ;;
  esac
fi
if [[ "$(install_package_manager "$OP_SYSTEM")" == apt ||
  "$(install_package_manager "$OP_SYSTEM")" == dnf ||
  "$(install_package_manager "$OP_SYSTEM")" == pacman ]]; then
  required_commands+=(ssh sshd tailscale bluetoothctl blueman-applet)
  case "$(uname -m)" in
    x86_64|aarch64) required_commands+=(rustdesk) ;;
  esac
fi
if [[ "$OP_SYSTEM" == nixos ]]; then
  required_commands+=(ssh tailscale bluetoothctl blueman-applet rustdesk nethogs sensors-detect podman podman-compose xfreerdp protoc rsvg-convert)
elif [[ "$OP_SYSTEM" == arch ]]; then
  required_commands+=(
    ssh sshd tailscale bluetoothctl blueman-applet nethogs sensors-detect
    podman podman-compose xfreerdp3 protoc rsvg-convert
    nmcli nm-connection-editor wpctl
    pavucontrol upower brightnessctl wl-copy yay code onboard wvkbd-mobintl
    chatgpt claude-desktop dolphin missioncenter gearlever warehouse flatseal
    obsidian podman-desktop GitDesktop ghostty qt6ct qt6ct-kde
    adw-gtk-theme breeze-icons less xdg-desktop-portal-kde xdg-terminal-exec
  )
  case "$ARCH_DESKTOP_CHOICE" in
    niri)
      required_commands+=(niri noctalia noctalia-greeter-session noctalia-greeter-apply-appearance keyd)
      ;;
    umbriel)
      required_commands+=(umbriel noctalia noctalia-greeter-session noctalia-greeter-apply-appearance)
      ;;
  esac
  if [[ "$(uname -m)" == x86_64 ]]; then
    # LinuxToys is an optional Rust-heavy AUR app.  Do not make a full
    # desktop setup fail only because its build needs several GiB of free
    # space (especially on small root volumes).
    required_commands+=(winboat womic)
  fi
fi
if [[ "$OP_SYSTEM" == pop || "$OP_SYSTEM" == ubuntu ]]; then
  required_commands+=(onboard wvkbd-mobintl)
  case "$(dpkg --print-architecture)" in
    amd64|arm64) required_commands+=(claude-desktop) ;;
  esac
fi
if [[ "$OP_SYSTEM" == lfs ]]; then
  required_commands+=(brew)
elif [[ "$OP_SYSTEM" != alpine && "$OP_SYSTEM" != nixos ]]; then
  required_commands+=(pyenv)
fi
if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" ]]; then
  required_commands+=(node npm pnpm prettier bun claude 9router wrangler vercel uv pyright ruff ty scons pre-commit)
  if [[ "$OP_SYSTEM" == nixos ]]; then
    required_commands+=(go gofmt rustc cargo rustfmt rust-analyzer gitleaks)
  else
    required_commands+=(go gofmt rustup rustc cargo rustfmt rust-analyzer gitleaks)
  fi
  if [[ "$OP_SYSTEM" != alpine && "$OP_SYSTEM" != lfs ]]; then
    required_commands+=(python)
  fi
fi

preflight_has_command() {
  local name=$1
  command -v "$name" >/dev/null 2>&1 && return 0
  case "$name" in
    fd) command -v fdfind >/dev/null 2>&1 && return 0 ;;
    bat) command -v batcat >/dev/null 2>&1 && return 0 ;;
    code)
      command -v flatpak >/dev/null 2>&1 &&
        flatpak list --app --columns=application 2>/dev/null |
        grep -Fxq com.visualstudio.code && return 0
      ;;
    node|npm)
      local candidate
      for candidate in "$HOME"/.nvm/versions/node/*/bin/"$name"; do
        [[ -x "$candidate" ]] && return 0
      done
      ;;
    chatgpt)
      [[ "$OP_SYSTEM" == arch ]] &&
        pacman -Q chatgpt-desktop >/dev/null 2>&1 && return 0
      ;;
    claude-desktop)
      [[ "$OP_SYSTEM" == arch ]] &&
        pacman -Q claude-desktop >/dev/null 2>&1 && return 0
      ;;
    linuxtoys)
      if [[ "$OP_SYSTEM" == arch ]] && {
        pacman -Q linuxtoys-bin >/dev/null 2>&1 ||
          pacman -Q linuxtoys >/dev/null 2>&1;
      }; then
        return 0
      fi
      ;;
    winboat)
      if [[ "$OP_SYSTEM" == arch ]] && {
        pacman -Q winboat-bin >/dev/null 2>&1 ||
          pacman -Q winboat >/dev/null 2>&1;
      }; then
        return 0
      fi
      ;;
    dolphin)
      command -v dolphin >/dev/null 2>&1 || {
        command -v flatpak >/dev/null 2>&1 &&
          flatpak list --app --columns=application 2>/dev/null |
          grep -Fxq org.kde.dolphin
      }
      return
      ;;
    missioncenter)
      command -v missioncenter >/dev/null 2>&1 || {
        command -v flatpak >/dev/null 2>&1 &&
          flatpak list --app --columns=application 2>/dev/null |
          grep -Fxq io.missioncenter.MissionCenter
      }
      return
      ;;
    gearlever|warehouse|flatseal|obsidian|podman-desktop)
      local flatpak_id
      case "$name" in
        gearlever) flatpak_id=it.mijorus.gearlever ;;
        warehouse) flatpak_id=io.github.flattool.Warehouse ;;
        flatseal) flatpak_id=com.github.tchx84.Flatseal ;;
        obsidian) flatpak_id=md.obsidian.Obsidian ;;
        podman-desktop) flatpak_id=io.podman_desktop.PodmanDesktop ;;
      esac
      command -v flatpak >/dev/null 2>&1 &&
        flatpak list --app --columns=application 2>/dev/null |
        grep -Fxq "$flatpak_id"
      return
      ;;
    GitDesktop)
      command -v gitdesktop >/dev/null 2>&1 ||
        flatpak_app_is_installed io.github.shiftey.Desktop
      return
      ;;
    qt6ct)
      command -v qt6ct >/dev/null 2>&1 ||
        pacman -Q qt6ct-kde >/dev/null 2>&1
      return
      ;;
    qt6ct-kde|adw-gtk-theme|breeze-icons|xdg-desktop-portal-kde)
      pacman -Q "$name" >/dev/null 2>&1
      return
      ;;
    wvkbd-mobintl)
      [[ "$OP_SYSTEM" == arch ]] && pacman -Q wvkbd >/dev/null 2>&1 && return 0
      ;;
    womic)
      [[ "$OP_SYSTEM" == arch ]] && pacman -Q womic >/dev/null 2>&1 && return 0
      ;;
  esac
  return 1
}

loginfo "Pré-verificação: itens já instalados serão pulados."
for required_command in "${required_commands[@]}"; do
  if preflight_has_command "$required_command"; then
    logsuccess "$required_command: já instalado"
  else
    loginfo "$required_command: pendente"
  fi
done

flatpak_apps=(
  it.mijorus.gearlever
  io.podman_desktop.PodmanDesktop
  io.github.flattool.Warehouse
  com.github.tchx84.Flatseal
  md.obsidian.Obsidian
  io.github.shiftey.Desktop
)
priority_flatpak_apps=()
priority_aur_packages=()

flatpak_app_is_installed() {
  command -v flatpak >/dev/null 2>&1 &&
    flatpak list --app --columns=application 2>/dev/null | grep -Fxq "$1"
}

install_priority_flatpaks() {
  local flatpak_app
  (( ${#priority_flatpak_apps[@]} )) || return 0

  if ! command -v flatpak >/dev/null 2>&1; then
    loginfo "Flatpak indisponível; editor prioritário ficará pendente."
    return 0
  fi

  run_install_job "Configure Flathub for priority apps" \
    flatpak remote-add --user --if-not-exists flathub \
    https://flathub.org/repo/flathub.flatpakrepo

  for flatpak_app in "${priority_flatpak_apps[@]}"; do
    # Arch prefers the AUR build of VS Code when it was installed successfully.
    if [[ "$flatpak_app" == com.visualstudio.code ]] &&
      command -v code >/dev/null 2>&1; then
      logsuccess "VS Code nativo já disponível; pulando o Flatpak."
    elif flatpak_app_is_installed "$flatpak_app"; then
      logsuccess "$flatpak_app já instalado; pulando."
    else
      run_install_job "Install priority Flatpak $flatpak_app" \
        flatpak install --user --noninteractive --assumeyes \
        flathub "$flatpak_app"
    fi
  done
  add_install_path "$HOME/.local/share/flatpak/exports/bin"
}

install_arch_aur_helper() {
  local build_root build_dir status
  [[ "$OP_SYSTEM" == arch ]] || return 0

  if command -v yay >/dev/null 2>&1; then
    logsuccess "Yay já instalado; pulando."
    return 0
  fi

  run_install_job "Install Arch AUR build prerequisites" \
    sudo pacman -Syu --needed git base-devel || return $?
  if ! command -v makepkg >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
    loginfo "makepkg ou Git indisponível; pulando a instalação do Yay/AUR."
    return 0
  fi

  build_root="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/aur-bootstrap"
  mkdir -p "$build_root"
  build_dir=$(mktemp -d "$build_root/yay.XXXXXX")
  if run_install_job "Clone Yay build files from AUR" \
    git clone --depth=1 https://aur.archlinux.org/yay.git "$build_dir/yay"; then
    status=0
  else
    status=$?
    rm -rf -- "$build_dir"
    return "$status"
  fi
  loginfo "Construindo Yay como usuário normal (makepkg nunca roda como root)..."
  if [[ "${OM_INSTALL_ASSUME_YES:-0}" == 1 ]]; then
    # shellcheck disable=SC2016 # $1 is expanded by the child Bash.
    if run_install_job "Build and install Yay" \
      bash -c 'cd -- "$1" && makepkg --syncdeps --install --needed --noconfirm' \
      dotfiles-yay "$build_dir/yay"; then
      status=0
    else
      status=$?
    fi
  else
    # shellcheck disable=SC2016 # $1 is expanded by the child Bash.
    if run_install_job "Build and install Yay" \
      bash -c 'cd -- "$1" && makepkg --syncdeps --install --needed' \
      dotfiles-yay "$build_dir/yay"; then
      status=0
    else
      status=$?
    fi
  fi
  rm -rf -- "$build_dir"
  (( status == 0 )) || return "$status"

  if command -v yay >/dev/null 2>&1; then
    logsuccess "Yay instalado e disponível no PATH."
  else
    logerror "Yay terminou sem disponibilizar o comando yay."
    return 1
  fi
}

install_priority_arch_aur_packages() {
  local aur_package
  [[ "$OP_SYSTEM" == arch ]] || return 0
  (( ${#priority_aur_packages[@]} )) || return 0

  if ! command -v yay >/dev/null 2>&1; then
    loginfo "Yay indisponível; o Flatpak prioritário será usado como alternativa."
    return 0
  fi

  for aur_package in "${priority_aur_packages[@]}"; do
    if command -v code >/dev/null 2>&1 || flatpak_app_is_installed com.visualstudio.code; then
      logsuccess "Editor já disponível; pulando $aur_package."
      continue
    fi
    if [[ "${OM_INSTALL_ASSUME_YES:-0}" == 1 ]]; then
      run_install_job "Install AUR $aur_package with Yay" \
        yay -S --needed --answerclean None --answerdiff None \
        --noconfirm "$aur_package"
    else
      run_install_job "Install AUR $aur_package with Yay" \
        yay -S --needed --answerclean None --answerdiff None "$aur_package"
    fi
  done
}

install_arch_aur_apps() {
  local aur_package installed=0
  local -a aur_packages=(chatgpt-desktop claude-desktop wvkbd snapd qt6ct-kde)
  [[ "$OP_SYSTEM" == arch ]] || return 0

  if [[ "$(uname -m)" == x86_64 ]]; then
    aur_packages+=(linuxtoys-bin winboat-bin womic)
  fi

  if ! command -v yay >/dev/null 2>&1; then
    loginfo "Yay indisponível; pulando os aplicativos AUR não prioritários."
    return 0
  fi

  for aur_package in "${aur_packages[@]}"; do
    installed=0
    case "$aur_package" in
      chatgpt-desktop) command -v chatgpt >/dev/null 2>&1 && installed=1 ;;
      claude-desktop) command -v claude-desktop >/dev/null 2>&1 && installed=1 ;;
      linuxtoys-bin)
        command -v linuxtoys >/dev/null 2>&1 && installed=1
        pacman -Q linuxtoys >/dev/null 2>&1 && installed=1
        ;;
      winboat-bin)
        command -v winboat >/dev/null 2>&1 && installed=1
        pacman -Q winboat >/dev/null 2>&1 && installed=1
        ;;
      wvkbd) command -v wvkbd-mobintl >/dev/null 2>&1 && installed=1 ;;
      qt6ct-kde) command -v qt6ct >/dev/null 2>&1 && installed=1 ;;
    esac
    pacman -Q "$aur_package" >/dev/null 2>&1 && installed=1

    if (( installed )); then
      logsuccess "$aur_package já instalado; pulando."
      continue
    fi

    if [[ "$aur_package" == linuxtoys-bin ]]; then
      local available_kib
      available_kib=$(df --output=avail -k "$HOME" 2>/dev/null | tail -n 1 | tr -d '[:space:]')
      if [[ "$available_kib" =~ ^[0-9]+$ ]] && (( available_kib < 8388608 )); then
        loginfo "Espaço livre insuficiente para compilar linuxtoys-bin (necessários ~8 GiB); pulando este app opcional."
        loginfo "Libere espaço e instale depois com: yay -S linuxtoys-bin"
        continue
      fi
    fi

    if [[ "${OM_INSTALL_ASSUME_YES:-0}" == 1 ]]; then
      run_install_job "Install Arch AUR app $aur_package" \
        yay -S --needed --answerclean None --answerdiff None \
        --noconfirm "$aur_package"
    else
      run_install_job "Install Arch AUR app $aur_package" \
        yay -S --needed --answerclean None --answerdiff None "$aur_package"
    fi
  done
}

install_arch_selected_desktop() {
  local -a native_packages=(noctalia noctalia-greeter greetd)
  local -a aur_packages=()
  local -a pacman_options=(-S --needed)
  [[ "$OP_SYSTEM" == arch ]] || return 0

  case "$ARCH_DESKTOP_CHOICE" in
    niri)
      native_packages+=(niri keyd xwayland-satellite)
      ;;
    umbriel)
      aur_packages+=(umbriel-git xdg-desktop-portal-umbriel-git)
      ;;
    *)
      loginfo "Mantendo a sessão gráfica atual; nenhuma configuração de Niri, Umbriel ou Noctalia será aplicada."
      return 0
      ;;
  esac

  [[ "${OM_INSTALL_ASSUME_YES:-0}" != 1 ]] || pacman_options+=(--noconfirm)
  run_install_job "Install shared Noctalia session packages" \
    sudo pacman "${pacman_options[@]}" "${native_packages[@]}" || return $?

  if ((${#aur_packages[@]})); then
    if ! command -v yay >/dev/null 2>&1; then
      logerror "Yay indisponível; não é possível instalar Umbriel pelo AUR."
      return 1
    fi
    if [[ "${OM_INSTALL_ASSUME_YES:-0}" == 1 ]]; then
      run_install_job "Install Umbriel and its XDG portal from the AUR" \
        yay -S --needed --answerclean None --answerdiff None --noconfirm \
        "${aur_packages[@]}" || return $?
    else
      run_install_job "Install Umbriel and its XDG portal from the AUR" \
        yay -S --needed --answerclean None --answerdiff None \
        "${aur_packages[@]}" || return $?
    fi
  fi

  configure_arch_selected_desktop
}

configure_arch_snapd() {
  [[ "$OP_SYSTEM" == arch ]] || return 0
  if ! pacman -Q snapd >/dev/null 2>&1; then
    loginfo "snapd não instalado; pulando ativação do Snap."
    return 0
  fi

  run_install_job "Enable Snap socket" sudo systemctl enable --now snapd.socket

  if [[ -L /snap ]] && [[ "$(readlink /snap)" == /var/lib/snapd/snap ]]; then
    logsuccess "Compatibilidade com snaps classic já configurada."
  elif [[ ! -e /snap && ! -L /snap ]]; then
    run_install_job "Create classic Snap compatibility path" \
      sudo ln -s /var/lib/snapd/snap /snap
  else
    loginfo "O caminho /snap já existe; preservando-o."
  fi
}

configure_arch_zram() {
  local source="$REPO_DIR/desktop/systemd/zram-generator.conf"
  local target=/etc/systemd/zram-generator.conf
  local backup
  [[ "$OP_SYSTEM" == arch ]] || return 0

  if [[ -f "$target" ]] && cmp -s "$source" "$target"; then
    logsuccess "zram-generator já está configurado para 12 GiB; mantendo."
    return 0
  fi

  if [[ -e "$target" || -L "$target" ]]; then
    backup="$target.bak.$(date '+%Y%m%d-%H%M%S')"
    run_install_job "Back up the current zram-generator configuration" \
      sudo cp -a -- "$target" "$backup"
    loginfo "Configuração anterior do zram salva em $backup."
  fi

  # shellcheck disable=SC2016 # Paths expand in the privileged child shell.
  run_install_job "Configure 12 GiB zram on Arch" \
    bash -c 'set -e; source=$1; target=$2; temporary="$target.dotfiles-tmp"; sudo install -D -m 0644 "$source" "$temporary"; sudo mv -fT "$temporary" "$target"' \
    dotfiles-zram "$source" "$target"
  logsuccess "zram configurado para 12 GiB; reinicie para aplicar."
}

configure_arch_laptop_services() {
  local wo_mic_modules_config=/etc/modules-load.d/wo-mic.conf
  [[ "$OP_SYSTEM" == arch ]] || return 0

  loginfo "Etapa 1: configurando ambiente Arch e serviços do notebook..."

  configure_arch_zram

  if command -v womic >/dev/null 2>&1; then
    if [[ ! -f "$wo_mic_modules_config" ]] ||
      ! grep -Fxq 'snd_aloop' "$wo_mic_modules_config"; then
      if [[ -e "$wo_mic_modules_config" || -L "$wo_mic_modules_config" ]]; then
        run_install_job "Back up the current WO Mic module-load configuration" \
          sudo cp -a "$wo_mic_modules_config" "$wo_mic_modules_config.bak"
      fi
      run_install_job "Load the WO Mic loopback sound card at boot" \
        sudo install -D -m 0644 "$REPO_DIR/desktop/modules-load.d/wo-mic.conf" \
        "$wo_mic_modules_config"
    fi
    run_install_job "Load the WO Mic loopback sound card now" sudo modprobe snd_aloop
  fi

  if command -v womic >/dev/null 2>&1; then
    backup_and_link "$REPO_DIR/desktop/alsa/wo-mic.conf" \
      "$HOME/.config/wo-mic/asound.conf"
  fi

  if command -v pipewire-pulse >/dev/null 2>&1 && command -v womic >/dev/null 2>&1; then
    backup_and_link \
      "$REPO_DIR/desktop/pipewire/pipewire-pulse.conf.d/52-wo-mic-source.conf" \
      "$HOME/.config/pipewire/pipewire-pulse.conf.d/52-wo-mic-source.conf"
  fi

  if command -v pipewire >/dev/null 2>&1 && command -v womic >/dev/null 2>&1; then
    backup_and_link "$REPO_DIR/desktop/bin/womic" "$HOME/.local/bin/womic"
  fi

  if systemctl is-active --quiet NetworkManager.service; then
    logsuccess "NetworkManager já está ativo."
  elif systemctl is-active --quiet systemd-networkd.service; then
    loginfo "systemd-networkd já controla a rede; preservando o serviço atual."
  else
    run_install_job "Enable NetworkManager for Wi-Fi and Ethernet" \
      sudo systemctl enable --now NetworkManager.service
  fi

  if command -v upower >/dev/null 2>&1; then
    run_install_job "Enable UPower for laptop battery status" \
      sudo systemctl enable --now upower.service
  fi
  if command -v bluetoothctl >/dev/null 2>&1; then
    run_install_job "Enable Bluetooth for pairing and input devices" \
      sudo systemctl enable --now bluetooth.service
  fi
  if pacman -Q power-profiles-daemon >/dev/null 2>&1 &&
    ! systemctl is-active --quiet tlp.service; then
    run_install_job "Enable power profiles for laptop" \
      sudo systemctl enable --now power-profiles-daemon.service
  fi

}

configure_arch_selected_desktop() {
  local display_manager_unit="" greeter_config_existed=0
  local keyd_config=/etc/keyd/default.conf
  local greetd_config=/etc/greetd/config.toml
  local greeter_config=/var/lib/noctalia-greeter/greeter.toml
  local greeter_command session_config
  [[ "$OP_SYSTEM" == arch && "$ARCH_DESKTOP_CHOICE" != keep ]] || return 0

  # Preserve the classic Dolphin layout with its visible menu bar. Panel
  # visibility remains user-controlled through View > Panels.
  if command -v kwriteconfig6 >/dev/null 2>&1; then
    kwriteconfig6 --file "$HOME/.config/dolphinrc" \
      --group MainWindow --key MenuBar Enabled
  fi
  # Dolphin persists panel visibility in the session state. Remove only that
  # stale session snapshot so the default layout returns (Places only), while
  # preserving the user's actual Dolphin configuration via the normal backup.
  if command -v dolphin >/dev/null 2>&1; then
    dolphin --quit >/dev/null 2>&1 || true
  fi
  local dolphin_session="$HOME/.config/session/dolphin_dolphin_dolphin"
  if [[ -e "$dolphin_session" || -L "$dolphin_session" ]]; then
    local dolphin_session_backup="$BACKUP_DIR/config/session/dolphin_dolphin_dolphin"
    mkdir -p "$(dirname "$dolphin_session_backup")"
    cp -a "$dolphin_session" "$dolphin_session_backup"
    rm -f "$dolphin_session"
    loginfo "Estado de painéis do Dolphin redefinido; backup em $dolphin_session_backup"
  fi

  backup_and_link "$REPO_DIR/desktop/$ARCH_DESKTOP_CHOICE/noctalia-config.toml" \
    "$HOME/.config/noctalia/config.toml"
  backup_and_link "$REPO_DIR/desktop/noctalia/preferences.toml" \
    "$HOME/.config/noctalia/preferences.toml"
  backup_and_link "$REPO_DIR/desktop/noctalia/noctalia.service" \
    "$HOME/.config/systemd/user/noctalia.service"
  # Versiona também as paletas usadas pelo shell Noctalia. Sem estes links,
  # a configuração principal pode carregar mas as cores/paleta ficam ausentes.
  if [[ -d "$REPO_DIR/desktop/noctalia/palettes" ]]; then
    local noctalia_palette
    while IFS= read -r -d '' noctalia_palette; do
      backup_and_link "$noctalia_palette" \
        "$HOME/.config/noctalia/palettes/${noctalia_palette##*/}"
    done < <(find "$REPO_DIR/desktop/noctalia/palettes" -maxdepth 1 -type f -print0)
  fi
  backup_and_link "$REPO_DIR/desktop/electron/chatgpt-flags.conf" \
    "$HOME/.config/chatgpt-flags.conf"
  run_install_job "Reload user systemd units" systemctl --user daemon-reload

  if [[ "$ARCH_DESKTOP_CHOICE" == niri ]]; then
    backup_and_link "$REPO_DIR/desktop/niri/config.kdl" \
      "$HOME/.config/niri/config.kdl"
    backup_and_link "$REPO_DIR/desktop/niri/niri-portals.conf" \
      "$HOME/.config/xdg-desktop-portal/niri-portals.conf"

    local vectora_desktop="$HOME/.local/share/applications/company.vectora.vectora.dev.desktop"
    if [[ -f "$vectora_desktop" ]]; then
      bash "$REPO_DIR/scripts/configure-vectora-wayland-launcher" "$vectora_desktop"
    fi

    if command -v keyd >/dev/null 2>&1; then
      if [[ ! -f "$keyd_config" ]] || ! cmp -s "$REPO_DIR/desktop/keyd/default.conf" "$keyd_config"; then
        if [[ -e "$keyd_config" || -L "$keyd_config" ]]; then
          mkdir -p "$BACKUP_DIR/system/keyd"
          run_install_job "Back up the current keyd configuration" \
            sudo cp -a "$keyd_config" "$BACKUP_DIR/system/keyd/default.conf"
          run_install_job "Set ownership of the keyd backup" \
            sudo chown "$(id -u):$(id -g)" "$BACKUP_DIR/system/keyd/default.conf"
          if [[ ! -e "$keyd_config.bak" && ! -L "$keyd_config.bak" ]]; then
            run_install_job "Create a sidecar keyd backup" \
              sudo cp -a "$keyd_config" "$keyd_config.bak"
          else
            loginfo "Backup keyd preexistente preservado em $keyd_config.bak."
          fi
        fi
        run_install_job "Configure Super tap to open the Noctalia launcher" \
          sudo install -D -m 0644 "$REPO_DIR/desktop/keyd/default.conf" "$keyd_config"
      fi
      if systemctl is-active --quiet keyd.service; then
        run_install_job "Apply the updated keyd mapping" sudo keyd reload
      else
        run_install_job "Enable the keyd keyboard remapping service" \
          sudo systemctl enable --now keyd.service
      fi
    fi
    session_config="$REPO_DIR/desktop/niri/greetd.toml"
  else
    if command -v keyd >/dev/null 2>&1 &&
      [[ -f "$keyd_config" ]] && cmp -s "$REPO_DIR/desktop/keyd/default.conf" "$keyd_config"; then
      mkdir -p "$BACKUP_DIR/system/keyd"
      run_install_job "Back up the DotFiles keyd config before selecting Umbriel" \
        sudo cp -a "$keyd_config" "$BACKUP_DIR/system/keyd/default.conf"
      run_install_job "Set ownership of the keyd backup" \
        sudo chown "$(id -u):$(id -g)" "$BACKUP_DIR/system/keyd/default.conf"
      if [[ -f "$keyd_config.bak" ]]; then
        run_install_job "Restore the prior keyd config for Umbriel" \
          sudo cp -a "$keyd_config.bak" "$keyd_config"
      else
        run_install_job "Remove the Niri-only keyd mapping" sudo rm -f "$keyd_config"
      fi
      run_install_job "Disable the Niri-only keyd mapping for Umbriel" \
        sudo systemctl disable --now keyd.service
    fi
    backup_and_link "$REPO_DIR/desktop/umbriel/config.toml" \
      "$HOME/.config/umbriel/config.toml"
    backup_and_link "$REPO_DIR/desktop/umbriel/umbriel-portals.conf" \
      "$HOME/.config/xdg-desktop-portal/umbriel-portals.conf"
    session_config="$REPO_DIR/desktop/umbriel/greetd.toml"
  fi

  if [[ ! -x /usr/bin/noctalia-greeter-session ]]; then
    loginfo "Noctalia Greeter indisponível; não alterando a tela de login."
    return 0
  fi

  if [[ -e "$greeter_config" ]]; then
    greeter_config_existed=1
  fi
  greeter_command=$(awk -F '"' '/^command[[:space:]]*=/ { print $2; exit }' "$session_config")
  if [[ -z "$greeter_command" ]]; then
    logerror "Comando de sessão ausente em $session_config."
    return 1
  fi

  if [[ ! -e "$greetd_config" ]] || ! grep -Fq "$greeter_command" "$greetd_config"; then
    if [[ -e "$greetd_config" ]]; then
      mkdir -p "$BACKUP_DIR/system/greetd"
      run_install_job "Back up the current greetd configuration" \
        sudo cp -a "$greetd_config" "$BACKUP_DIR/system/greetd/config.toml"
      run_install_job "Set ownership of the greetd backup" \
        sudo chown "$(id -u):$(id -g)" "$BACKUP_DIR/system/greetd/config.toml"
    fi
    run_install_job "Configure Noctalia Greeter for $ARCH_DESKTOP_CHOICE" \
      sudo install -D -m 0644 "$session_config" "$greetd_config"
  else
    logsuccess "greetd já está configurado para $ARCH_DESKTOP_CHOICE pelo Noctalia Greeter."
  fi

  if (( ! greeter_config_existed )); then
    run_install_job "Initialize Noctalia Greeter system state" \
      sudo noctalia-greeter-apply-appearance --setup-system
    if getent passwd greeter >/dev/null 2>&1; then
      run_install_job "Set ABNT2 layout for Noctalia login screen" \
        sudo install -o root -g greeter -m 0640 \
        "$REPO_DIR/desktop/greetd/greeter.toml" "$greeter_config"
    fi
  else
    loginfo "Configuração existente do Noctalia Greeter preservada."
  fi

  display_manager_unit=$(systemctl show --property=FragmentPath --value \
    display-manager.service 2>/dev/null || true)
  display_manager_unit=${display_manager_unit##*/}
  if [[ -n "$display_manager_unit" && "$display_manager_unit" != greetd.service ]]; then
    loginfo "Desativando $display_manager_unit no próximo boot para usar Noctalia Greeter."
    run_install_job "Disable previous display manager for next boot" \
      sudo systemctl disable "$display_manager_unit"
  fi
  if [[ "$(systemctl is-enabled greetd.service 2>/dev/null || true)" == enabled ]]; then
    logsuccess "Noctalia Greeter já está habilitado para o próximo boot."
    return 0
  fi
  run_install_job "Enable Noctalia Greeter for next boot" sudo systemctl enable greetd.service
}

if ! command -v google-chrome-stable >/dev/null 2>&1 &&
  ! command -v google-chrome >/dev/null 2>&1 &&
  ! flatpak_app_is_installed com.google.Chrome; then
  flatpak_apps+=(com.google.Chrome)
fi
if ! command -v minecraft-launcher >/dev/null 2>&1 &&
  ! flatpak_app_is_installed com.mojang.Minecraft; then
  flatpak_apps+=(com.mojang.Minecraft)
fi
if ! command -v obs >/dev/null 2>&1 &&
  ! flatpak_app_is_installed com.obsproject.Studio; then
  flatpak_apps+=(com.obsproject.Studio)
fi

# Keep the primary text editor in the first system stage. On Arch, prefer the
# official VS Code binary packaged in AUR, with Flathub as a fallback.
for priority_app in io.missioncenter.MissionCenter com.github.hluk.copyq org.kde.dolphin; do
  if ! flatpak_app_is_installed "$priority_app"; then
    case "$priority_app" in
      com.github.hluk.copyq)
        command -v copyq >/dev/null 2>&1 || priority_flatpak_apps+=("$priority_app")
        ;;
      org.kde.dolphin)
        command -v dolphin >/dev/null 2>&1 || priority_flatpak_apps+=("$priority_app")
        ;;
      *) priority_flatpak_apps+=("$priority_app") ;;
    esac
  fi
done
if ! command -v code >/dev/null 2>&1 &&
  ! flatpak_app_is_installed com.visualstudio.code; then
  priority_flatpak_apps+=(com.visualstudio.code)
  if [[ "$OP_SYSTEM" == arch ]]; then
    priority_aur_packages+=(visual-studio-code-bin)
  fi
fi
if ! command -v firefox >/dev/null 2>&1 &&
  ! flatpak_app_is_installed org.mozilla.firefox; then
  flatpak_apps+=(org.mozilla.firefox)
fi
if ! command -v libreoffice >/dev/null 2>&1 &&
  ! flatpak_app_is_installed org.libreoffice.LibreOffice; then
  flatpak_apps+=(org.libreoffice.LibreOffice)
fi
if ! command -v steam >/dev/null 2>&1 &&
  ! flatpak_app_is_installed com.valvesoftware.Steam; then
  flatpak_apps+=(com.valvesoftware.Steam)
fi
artcraft_flatpak_apps=()
if ! command -v artcraft-launcher >/dev/null 2>&1 &&
  ! flatpak_app_is_installed ai.storyteller.artcraft-launcher; then
  artcraft_flatpak_apps+=(ai.storyteller.artcraft-launcher)
fi
cosmic_flatpak_apps=()
if [[ "$OP_SYSTEM" == "pop" ]]; then
  cosmic_flatpak_apps=(
    io.github.marcelogomes90.cosmic-ext-applet-status-hub
  )
fi
for flatpak_app in "${flatpak_apps[@]}"; do
  if command -v flatpak >/dev/null 2>&1 &&
    flatpak list --app --columns=application 2>/dev/null | grep -Fxq "$flatpak_app"; then
    logsuccess "$flatpak_app: já instalado"
  else
    loginfo "$flatpak_app: pendente (Flatpak)"
  fi
done
for flatpak_app in "${priority_flatpak_apps[@]}"; do
  if flatpak_app_is_installed "$flatpak_app"; then
    logsuccess "$flatpak_app: já instalado"
  else
    loginfo "$flatpak_app: prioritário pendente (Flatpak)"
  fi
done
if [[ "$OP_SYSTEM" == arch ]]; then
  if command -v yay >/dev/null 2>&1; then
    logsuccess "yay: já instalado"
  else
    loginfo "yay: pendente (AUR)"
  fi
  for aur_package in "${priority_aur_packages[@]}"; do
    if pacman -Q "${aur_package%-bin}" >/dev/null 2>&1 || command -v code >/dev/null 2>&1; then
      logsuccess "$aur_package: já atendido"
    else
      loginfo "$aur_package: prioritário pendente (AUR)"
    fi
  done
fi
for flatpak_app in "${cosmic_flatpak_apps[@]}"; do
  if command -v flatpak >/dev/null 2>&1 &&
    flatpak list --app --columns=application 2>/dev/null | grep -Fxq "$flatpak_app"; then
    logsuccess "$flatpak_app: já instalado"
  else
    loginfo "$flatpak_app: pendente (COSMIC Flatpak)"
  fi
done

if [[ "$(install_package_manager "$OP_SYSTEM")" == apt ]] &&
  [[ "$(dpkg --print-architecture)" == amd64 ]]; then
  for deb_package in linuxtoys winboat; do
    if dpkg-query -W -f='${db:Status-Abbrev}' "$deb_package" 2>/dev/null | grep -q '^ii'; then
      logsuccess "$deb_package: já instalado"
    else
      loginfo "$deb_package: pendente"
    fi
  done
fi
confirm_installation
configure_install_interaction

if [[ "${OM_INSTALL_ASSUME_YES:-0}" == "1" ]]; then
  loginfo "Unattended mode: prompts disabled; sudo must already be authorized."
fi

# Pop!_OS and Ubuntu use APT.
install_claude_desktop() {
  local architecture
  architecture=$(dpkg --print-architecture)
  case "$architecture" in
    amd64|arm64) ;;
    *)
      loginfo "Claude Desktop não publica pacote para $architecture; pulando."
      return 0
      ;;
  esac

  # Use Anthropic's signed repository so normal APT updates keep the app current.
  # shellcheck disable=SC2016 # The child Bash validates and installs Anthropic's key.
  run_install_job "Configure Claude Desktop APT repository" bash -c '
    set -Eeuo pipefail
    key_file=$(mktemp)
    trap '\''rm -f -- "$key_file"'\'' EXIT
    curl -fsSLo "$key_file" https://downloads.claude.ai/claude-desktop/key.asc
    fingerprint=$(gpg --show-keys --with-colons "$key_file" |
      sed -n "s/^fpr:::::::::\\([^:]*\\):/\\1/p" | head -n 1)
    [[ "$fingerprint" == 31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE ]] || {
      printf "Claude Desktop signing key fingerprint did not match.\\n" >&2
      exit 1
    }
    sudo install -D -o root -g root -m 0644 "$key_file" \
      /usr/share/keyrings/claude-desktop-archive-keyring.asc
    printf "%s\\n" \
      "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" |
      sudo tee /etc/apt/sources.list.d/claude-desktop.list >/dev/null
  ' dotfiles-claude-desktop-repository
  run_install_job "APT index update for Claude Desktop" sudo apt-get update

  if dpkg-query -W -f='${db:Status-Abbrev}' claude-desktop 2>/dev/null | grep -q '^ii'; then
    logsuccess "Claude Desktop já instalado; pulando."
  else
    run_install_job "Install Claude Desktop" sudo apt-get install -y claude-desktop
  fi
}

install_apt_platform_packages() {
  local packages=(
    ca-certificates
    curl
    gnupg
    wget
    git
    build-essential
    make
    pkg-config
    fzf
    fd-find
    bat
    shellcheck
    python3
    python3-venv
    python3-pip
    protobuf-compiler
    ffmpeg
    librsvg2-bin
    flatpak
    shared-mime-info
    desktop-file-utils
    bluez
    blueman
    locales
    onboard
    wvkbd
    openssh-client
    openssh-server
    xdg-utils
    unzip
    vlc
    lm-sensors
    nethogs
    podman
    podman-compose
    freerdp3-x11
    libssl-dev
    zlib1g-dev
    libbz2-dev
    libreadline-dev
    libsqlite3-dev
    libffi-dev
    libgdbm-dev
    liblzma-dev
    libncurses-dev
    xz-utils
    tk-dev
    uuid-dev
  )

  loginfo "Atualizando índices do APT..."
  run_install_job "APT index update" sudo apt-get update

  local missing_packages=() package
  for package in "${packages[@]}"; do
    if ! dpkg-query -W -f='${db:Status-Abbrev}' "$package" 2>/dev/null | grep -q '^ii'; then
      missing_packages+=("$package")
    fi
  done
  if (( ${#missing_packages[@]} )); then
    loginfo "Instalando pacotes essenciais ausentes: ${missing_packages[*]}"
    run_install_job "APT essential packages" sudo apt-get install -y "${missing_packages[@]}"
  else
    logsuccess "Pacotes essenciais já instalados; pulando."
  fi

  install_claude_desktop

  # Fastfetch is absent from the default Ubuntu 24.04 repositories.
  if ! command -v fastfetch >/dev/null 2>&1; then
    if ! apt-cache show fastfetch >/dev/null 2>&1; then
      loginfo "Fastfetch indisponível nos repositórios atuais."
      loginfo "Configurando repositório do Fastfetch..."

      run_install_job "Install software-properties-common" \
        sudo apt-get install -y software-properties-common

      run_install_job "Add Fastfetch PPA" sudo add-apt-repository -y \
        ppa:zhangsongcui3371/fastfetch

      run_install_job "APT index update for Fastfetch" sudo apt-get update
    fi

    loginfo "Instalando Fastfetch..."
    run_install_job "Install Fastfetch" sudo apt-get install -y fastfetch
  else
    logsuccess "Fastfetch já está instalado."
  fi
}

loginfo "Instalando dependências da plataforma: $OP_SYSTEM"

case "$OP_SYSTEM" in
  pop|ubuntu)
    install_apt_platform_packages
    ;;

  *)
    install_platform_packages "$OP_SYSTEM"
    ;;
esac
hash -r

# Install generic desktop tools before language toolchains. The selected Arch
# compositor is handled separately; "keep" leaves all session configs alone.
configure_arch_laptop_services
install_arch_aur_helper
install_arch_selected_desktop
install_priority_arch_aur_packages
install_priority_flatpaks
configure_default_desktop_apps
hash -r

# Install Tailscale from its official package repository where the upstream
# installer supports the distro. Arch gets the package from its native repo.
install_tailscale() {
  local manager
  manager=$(install_package_manager "$OP_SYSTEM") || return $?

  if command -v tailscale >/dev/null 2>&1; then
    logsuccess "Tailscale já instalado; pulando."
  elif [[ "$manager" == apt || "$manager" == dnf ]]; then
    run_remote_script /bin/sh https://tailscale.com/install.sh
  elif [[ "$manager" == pacman ]]; then
    logerror "Tailscale não foi encontrado após instalar os pacotes da plataforma."
    return 1
  else
    loginfo "Tailscale não está automatizado para $OP_SYSTEM; pulando."
    return 0
  fi

  if [[ "$OP_SYSTEM" == nixos ]]; then
    loginfo "Tailscale está no perfil Nix; habilite services.tailscale.enable na configuração do NixOS."
  elif command -v tailscale >/dev/null 2>&1 && command -v systemctl >/dev/null 2>&1; then
    run_install_job "Enable Tailscale service" sudo systemctl enable --now tailscaled.service
    if ! tailscale status >/dev/null 2>&1; then
      loginfo "Para autenticar este computador no tailnet, execute: sudo tailscale up"
    fi
  fi
}

install_tailscale

# Keep SSH available over the private Tailscale network after reboot.
if [[ "$OP_SYSTEM" == nixos ]]; then
  loginfo "No NixOS, habilite services.tailscale.enable, services.openssh.enable, hardware.bluetooth.enable, services.blueman.enable e virtualisation.podman.enable na configuração declarativa."
elif command -v systemctl >/dev/null 2>&1; then
  case "$(install_package_manager "$OP_SYSTEM")" in
    apt)
      run_install_job "Enable SSH server" sudo systemctl enable --now ssh.service
      ;;
    dnf|pacman)
      run_install_job "Enable SSH server" sudo systemctl enable --now sshd.service
      ;;
  esac
  if command -v bluetoothctl >/dev/null 2>&1; then
    run_install_job "Enable Bluetooth service" sudo systemctl enable --now bluetooth.service
  fi
fi

# Homebrew is required only for Linux From Scratch.
if [[ "$OP_SYSTEM" == lfs ]]; then
  install_homebrew
fi

# APT compatibility aliases.
if [[ "$(install_package_manager "$OP_SYSTEM")" == apt ]]; then
  mkdir -p "$HOME/.local/bin"

  if ! command -v fd >/dev/null 2>&1 && command -v fdfind >/dev/null 2>&1; then
    ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
  fi

  if ! command -v bat >/dev/null 2>&1 && command -v batcat >/dev/null 2>&1; then
    ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
  fi
fi

# JavaScript/TypeScript toolchain: Node.js, pnpm, Bun and global CLIs.
if [[ "$OP_SYSTEM" == lfs ]]; then
  loginfo "LFS: using native tools and Homebrew."

elif [[ "$OP_SYSTEM" == alpine ]]; then
  loginfo "Alpine: using apk Node/Python."

elif [[ "$OP_SYSTEM" == nixos ]]; then
  loginfo "Configurando Node.js e Bun pelo perfil Nix..."
  local_missing_nix_tools=()
  for nix_tool in nodejs bun; do
    case "$nix_tool" in
      nodejs) nix_command=node ;;
      bun) nix_command=bun ;;
    esac
    if ! command -v "$nix_command" >/dev/null 2>&1; then
      local_missing_nix_tools+=("$nix_tool")
    fi
  done
  if (( ${#local_missing_nix_tools[@]} )); then
    nix_profile_install_packages "${local_missing_nix_tools[@]}"
  fi

else
  export NVM_DIR="$HOME/.nvm"

  if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
    loginfo "Instalando nvm..."

    require_new_toolchain_dir "$NVM_DIR"
    mkdir -p "$NVM_DIR"

    run_remote_script /bin/bash \
      https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh
  fi

  if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" ]]; then
    loginfo "Configurando Node.js e ferramentas Bun..."

    # NVM uses unset variables internally, so load and invoke it without Bash
    # nounset. The installer remains strict for every other command.
    set +u
    # shellcheck disable=SC1091
    . "$NVM_DIR/nvm.sh"

    if [[ "$(nvm version 'lts/*')" == "N/A" ]]; then
      # shellcheck disable=SC2016 # The child Bash expands NVM_DIR.
      run_install_job "Install Node.js LTS with nvm" bash -c \
        'source "$NVM_DIR/nvm.sh" && nvm install --lts'
    else
      logsuccess "Node.js LTS já instalado pelo NVM; pulando instalação."
    fi
    nvm alias default "lts/*" >/dev/null
    if nvm use --silent default >/dev/null 2>&1; then
      add_install_path "$NVM_BIN"
      set -u
    else
      nvm_status=$?
      set -u
      logerror "Não foi possível ativar o Node.js LTS pelo NVM (código $nvm_status)."
      exit "$nvm_status"
    fi
  else
    loginfo "Toolchain setup skipped."
  fi
fi

# Bun, Claude Code and 9Router.
if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" ]]; then

  if [[ "$OP_SYSTEM" == nixos ]]; then
    command -v bun >/dev/null 2>&1 || nix_profile_install_packages bun
  elif [[ ! -x "$BUN_INSTALL/bin/bun" ]]; then
    loginfo "Instalando Bun..."
    run_remote_script /bin/bash https://bun.com/install
  fi

  bun_executable=""
  if [[ "$OP_SYSTEM" == nixos ]]; then
    bun_executable=$(command -v bun 2>/dev/null || true)
  elif [[ -x "$BUN_INSTALL/bin/bun" ]]; then
    bun_executable="$BUN_INSTALL/bin/bun"
  fi

  if [[ -n "$bun_executable" ]]; then
    add_install_path "$BUN_INSTALL/bin" "$PNPM_HOME"

    if [[ ! -x "$BUN_INSTALL/bin/pnpm" && ! -x "$PNPM_HOME/pnpm" ]]; then
      run_install_job "Install pnpm with Bun" "$bun_executable" \
        add --global pnpm
      add_install_path "$BUN_INSTALL/bin" "$PNPM_HOME"
    fi

    if [[ ! -x "$BUN_INSTALL/bin/prettier" ]]; then
      run_install_job "Install Prettier with Bun" "$bun_executable" \
        add --global prettier
      add_install_path "$BUN_INSTALL/bin"
    fi

    if [[ ! -x "$BUN_INSTALL/bin/claude" ]]; then
      loginfo "Instalando Claude Code CLI..."

      run_install_job "Install Claude Code with Bun" \
        "$bun_executable" add --global @anthropic-ai/claude-code
      add_install_path "$BUN_INSTALL/bin" "$HOME/.local/bin"
    fi

    router_version=""
    if [[ -f "$BUN_INSTALL/install/global/node_modules/9router/package.json" ]]; then
      router_version=$(node -p "require('$BUN_INSTALL/install/global/node_modules/9router/package.json').version" 2>/dev/null || true)
    fi
    if [[ ! -x "$BUN_INSTALL/bin/9router" ]] || [[ "$router_version" != 0.5.128 ]]; then
      loginfo "Instalando 9Router CLI..."

      run_install_job "Install 9Router with Bun" \
        "$bun_executable" add --global 9router@0.5.128
      add_install_path "$BUN_INSTALL/bin" "$HOME/.local/bin"
    fi

    # 9Router's published CLI currently imports Next.js from its custom
    # server, but some releases omit it from dependencies. Keep the runtime
    # dependency in Bun's global module path so `9router` starts reliably.
    next_runtime_version=""
    if [[ -f "$BUN_INSTALL/install/global/node_modules/next/package.json" ]]; then
      next_runtime_version=$(node -p "require('$BUN_INSTALL/install/global/node_modules/next/package.json').version" 2>/dev/null || true)
    fi
    if [[ -x "$BUN_INSTALL/bin/9router" ]] &&
      [[ "$next_runtime_version" != 16.4.6 ]]; then
      run_install_job "Repair 9Router Next.js runtime" \
        "$bun_executable" add --global next@16.4.6 react@19.2.4 react-dom@19.2.4
    fi

    if [[ ! -x "$BUN_INSTALL/bin/wrangler" ]]; then
      run_install_job "Install Cloudflare Wrangler with Bun" \
        "$bun_executable" add --global wrangler
      add_install_path "$BUN_INSTALL/bin"
    fi

    if [[ ! -x "$BUN_INSTALL/bin/vercel" ]]; then
      run_install_job "Install Vercel CLI with Bun" \
        "$bun_executable" add --global vercel
      add_install_path "$BUN_INSTALL/bin"
    fi
  else
    loginfo "Bun indisponível; pulando ferramentas globais do Bun."
  fi
fi

# Python toolchain follows the JavaScript/TypeScript toolchain.
loginfo "Configurando a toolchain Python..."
if configure_install_python; then
  add_install_path \
    "$HOME/.local/bin" \
    "$HOME/.pyenv/bin" \
    "$HOME/.pyenv/shims" \
    "${NVM_BIN:-}"
  if [[ "$OP_SYSTEM" == nixos ]] &&
    ! command -v python >/dev/null 2>&1 &&
    command -v python3 >/dev/null 2>&1 &&
    [[ ! -e "$HOME/.local/bin/python" && ! -L "$HOME/.local/bin/python" ]]; then
    mkdir -p "$HOME/.local/bin"
    ln -s "$(command -v python3)" "$HOME/.local/bin/python"
    add_install_path "$HOME/.local/bin"
  fi
  logsuccess "Python setup completed."
else
  python_status=$?

  python_failure="Python: $PYTHON_SETUP_STEP (exit $python_status)."

  logerror "$python_failure"
  loginfo "Continuando instalação das demais ferramentas."
fi

# Go is installed from the official release archive under the user's home so
# the complete, current toolchain is available without a system-wide overwrite.
install_go_toolchain() {
  local go_arch
  if [[ -x "$HOME/.local/share/go/bin/go" ]]; then
    logsuccess "Go já instalado em ~/.local/share/go; pulando."
    add_install_path "$HOME/.local/share/go/bin" "$GOPATH/bin"
    return 0
  fi

  case "$(uname -m)" in
    x86_64) go_arch=amd64 ;;
    aarch64|arm64) go_arch=arm64 ;;
    armv6l|armv7l|armv8l) go_arch=armv6l ;;
    i386|i486|i586|i686) go_arch=386 ;;
    ppc64le) go_arch=ppc64le ;;
    s390x) go_arch=s390x ;;
    riscv64) go_arch=riscv64 ;;
    *) logerror "Arquitetura sem toolchain Go automatizada: $(uname -m)"; return 1 ;;
  esac

  mkdir -p "$HOME/.local/share"
  # shellcheck disable=SC2016 # The script is evaluated by the child Bash.
  run_install_job "Install latest Go toolchain" bash -c '
    set -Eeuo pipefail
    go_arch=$1
    work_dir=$(mktemp -d)
    stage_dir=$(mktemp -d "$HOME/.local/share/.go-install.XXXXXX")
    trap '\''rm -rf -- "$work_dir" "$stage_dir"'\'' EXIT
    metadata=$(curl -fsSL "https://go.dev/dl/?mode=json")
    release_asset=$(printf "%s" "$metadata" | python3 -c \
      '\''import json,sys
arch=sys.argv[1]
releases=json.load(sys.stdin)
release=next(item for item in releases if item.get("stable"))
asset=next(item for item in release["files"] if item["os"] == "linux" and item["arch"] == arch and item["kind"] == "archive")
print(asset["filename"], asset["sha256"])'\'' "$go_arch")
    read -r archive_name archive_sha256 <<< "$release_asset"
    [[ -n "$archive_name" && -n "$archive_sha256" ]]
    archive_path="$work_dir/$archive_name"
    curl -fL "https://go.dev/dl/$archive_name" -o "$archive_path"
    printf "%s  %s\\n" "$archive_sha256" "$archive_path" | sha256sum --check --status
    tar -xzf "$archive_path" -C "$stage_dir"
    [[ -x "$stage_dir/go/bin/go" ]]
    if [[ -e "$HOME/.local/share/go" || -L "$HOME/.local/share/go" ]]; then
      printf "Refusing to replace existing Go directory: %s\\n" "$HOME/.local/share/go" >&2
      exit 1
    fi
    mv -- "$stage_dir/go" "$HOME/.local/share/go"
  ' dotfiles-go "$go_arch"
  add_install_path "$HOME/.local/share/go/bin" "$GOPATH/bin"
}

install_rust_toolchain() {
  if ! command -v rustup >/dev/null 2>&1; then
    run_remote_script /bin/sh https://sh.rustup.rs \
      -y --profile default --default-toolchain stable --no-modify-path
  fi

  if ! command -v rustup >/dev/null 2>&1; then
    loginfo "rustup indisponível; pulando configuração Rust."
    return 0
  fi

  add_install_path "$HOME/.cargo/bin"
  run_install_job "Install Rust stable toolchain" \
    rustup toolchain install stable --profile default
  run_install_job "Set Rust stable as default" rustup default stable
  run_install_job "Install Rust developer components" \
    rustup component add rustfmt clippy rust-analyzer rust-src --toolchain stable
}

install_gitleaks() {
  if command -v gitleaks >/dev/null 2>&1; then
    logsuccess "Gitleaks já instalado; pulando."
    return 0
  fi

  if ! command -v go >/dev/null 2>&1; then
    loginfo "Go indisponível; Gitleaks ficará pendente para a verificação final."
    return 0
  fi

  mkdir -p "$HOME/.local/bin"
  run_install_job "Install Gitleaks globally with Go" \
    env GOBIN="$HOME/.local/bin" go install github.com/zricethezav/gitleaks/v8@latest
  add_install_path "$HOME/.local/bin"
}

if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" ]]; then
  if [[ "$OP_SYSTEM" == nixos ]]; then
    loginfo "Configurando a toolchain Go, Rust e Gitleaks pelo perfil Nix..."
    local_missing_nix_tool_packages=()
    local_nix_tool_packages=(go rustc cargo rustfmt clippy rust-analyzer gitleaks)
    local_nix_tool_commands=(go rustc cargo rustfmt clippy-driver rust-analyzer gitleaks)
    for ((nix_tool_index = 0; nix_tool_index < ${#local_nix_tool_packages[@]}; nix_tool_index++)); do
      if ! command -v "${local_nix_tool_commands[$nix_tool_index]}" >/dev/null 2>&1; then
        local_missing_nix_tool_packages+=("${local_nix_tool_packages[$nix_tool_index]}")
      fi
    done
    if (( ${#local_missing_nix_tool_packages[@]} )); then
      nix_profile_install_packages "${local_missing_nix_tool_packages[@]}"
    fi
  else
    loginfo "Configurando a toolchain Go..."
    install_go_toolchain

    loginfo "Configurando a toolchain Rust para desenvolvimento..."
    install_rust_toolchain

    loginfo "Instalando Gitleaks globalmente..."
    install_gitleaks
  fi
fi

# Git is a bootstrap dependency for NVM/pyenv; install gh and the terminal/
# desktop tools after Python, then configure Git below.
install_post_python_packages() {
  local manager requested package
  local -a packages=()
  manager=$(install_package_manager "$OP_SYSTEM") || return $?

  case "$manager" in
    apt|dnf|pacman|apk|linuxbrew|nix) ;;
    *) logerror "Gerenciador não suportado para ferramentas pós-Python: $manager"; return 1 ;;
  esac

  for requested in "$@"; do
    case "$requested:$manager" in
      gh:pacman|gh:apk) package=github-cli ;;
      adb:pacman) package=android-tools ;;
      zsh:nix) package=zsh ;;
      tmux:nix) package=tmux ;;
      *) package=$requested ;;
    esac
    if ! command -v "$requested" >/dev/null 2>&1; then
      packages+=("$package")
    fi
  done
  (( ${#packages[@]} )) || return 0

  loginfo "Instalando ferramentas pós-Python: $*..."
  case "$manager" in
    apt)
      run_install_job "Install $* with APT" \
        sudo apt-get install -y "${packages[@]}"
      ;;
    dnf)
      run_install_job "Install $* with DNF" \
        sudo dnf install -y "${packages[@]}"
      ;;
    pacman)
      local -a pacman_options=(-S --needed)
      [[ "${OM_INSTALL_ASSUME_YES:-0}" != 1 ]] || pacman_options+=(--noconfirm)
      run_install_job "Install $* with Pacman" \
        sudo pacman "${pacman_options[@]}" "${packages[@]}"
      ;;
    nix)
      nix_profile_install_packages "${packages[@]}"
      ;;
    apk)
      run_install_job "Install $* with APK" \
        run_install_privileged "$OP_SYSTEM" apk add "${packages[@]}"
      ;;
    linuxbrew)
      run_install_job "Install $* with Homebrew" \
        brew install "${packages[@]}"
      ;;
  esac
}

install_post_python_packages gh adb

# Authenticate GitHub CLI from the source checkout's .env without sourcing the
# file or exposing its token in logs. The environment file is intentionally not
# copied to ~/dotfiles, so prefer the checkout this installer was launched from.
authenticate_gh_from_dotenv() {
  local dotenv_file token_key

  if ! command -v gh >/dev/null 2>&1; then
    loginfo "gh indisponível; pulando autenticação pelo .env."
    return 0
  fi

  if [[ -f "$SOURCE_REPO_DIR/.env" ]]; then
    dotenv_file="$SOURCE_REPO_DIR/.env"
  elif [[ -f "$REPO_DIR/.env" ]]; then
    dotenv_file="$REPO_DIR/.env"
  else
    loginfo "Arquivo .env não encontrado; pulando autenticação do gh."
    return 0
  fi

  token_key=$(awk '
    function trim(value) {
      sub(/^[[:space:]]+/, "", value)
      sub(/[[:space:]]+$/, "", value)
      return value
    }
    {
      line=$0
      sub(/^[[:space:]]+/, "", line)
      if (line == "" || line ~ /^#/) next
      sub(/^export[[:space:]]+/, "", line)
      separator=index(line, "=")
      if (!separator) next
      name=trim(substr(line, 1, separator-1))
      if (name == "GH_TOKEN" || name == "GITHUB_TOKEN") {
        print name
        exit
      }
    }
  ' "$dotenv_file")

  if [[ -z "$token_key" ]]; then
    loginfo ".env não contém a chave GH_TOKEN ou GITHUB_TOKEN; pulando login."
    return 0
  fi

  loginfo "Tentando autenticar o gh usando a chave $token_key do .env..."
  if awk -v wanted="$token_key" '
    function trim(value) {
      sub(/^[[:space:]]+/, "", value)
      sub(/[[:space:]]+$/, "", value)
      return value
    }
    {
      line=$0
      sub(/^[[:space:]]+/, "", line)
      sub(/^export[[:space:]]+/, "", line)
      separator=index(line, "=")
      if (!separator) next
      name=trim(substr(line, 1, separator-1))
      if (name != wanted) next
      value=trim(substr(line, separator+1))
      if (length(value) >= 2 &&
          ((substr(value, 1, 1) == "\"" && substr(value, length(value), 1) == "\"") ||
           (substr(value, 1, 1) == "\047" && substr(value, length(value), 1) == "\047"))) {
        value=substr(value, 2, length(value)-2)
      } else {
        sub(/[[:space:]]+#.*/, "", value)
      }
      print value
      exit
    }
  ' "$dotenv_file" | gh auth login --hostname github.com --with-token >/dev/null 2>&1; then
    logsuccess "gh autenticado com a chave $token_key do .env."
  else
    loginfo "Autenticação do gh pelo .env falhou; continuando a instalação."
  fi
}

authenticate_gh_from_dotenv

install_gh_stack_extension() {
  if ! command -v gh >/dev/null 2>&1; then
    loginfo "gh indisponível; pulando a extensão gh-stack."
    return 0
  fi

  if gh extension list 2>/dev/null | awk '$2 == "github/gh-stack" { found = 1 } END { exit !found }'; then
    logsuccess "Extensão github/gh-stack já instalada; pulando."
    return 0
  fi

  run_install_job "Install GitHub CLI extension gh-stack" \
    gh extension install github/gh-stack
}

install_gh_stack_extension

# Install the official ChatGPT desktop package on APT systems. The package
# registers its signed update source during installation.
install_chatgpt_desktop() {
  local architecture
  case "$OP_SYSTEM:${VERSION_ID:-}" in
    pop:*|ubuntu:24.04|ubuntu:26.04|debian:13) ;;
    *) return 0 ;;
  esac
  [[ "$(install_package_manager "$OP_SYSTEM")" == apt ]] || return 0
  command -v chatgpt >/dev/null 2>&1 && {
    logsuccess "ChatGPT Desktop já instalado; pulando."
    return 0
  }

  case "$(dpkg --print-architecture)" in
    amd64) architecture=amd64 ;;
    arm64) architecture=arm64 ;;
    *) loginfo "ChatGPT Desktop não tem pacote para $(dpkg --print-architecture); pulando."; return 0 ;;
  esac

  # shellcheck disable=SC2016 # The child Bash expands the package URL argument.
  run_install_job "Install ChatGPT Desktop" bash -c '
    set -Eeuo pipefail
    deb_file=$(mktemp --suffix=.deb /tmp/chatgpt.XXXXXX)
    trap '\''rm -f "$deb_file"'\'' EXIT
    chmod 644 "$deb_file"
    curl -fL "https://persistent.oaistatic.com/codex-app-prod/linux/deb/latest/chatgpt_${1}.deb" -o "$deb_file"
    sudo apt-get install -y "$deb_file"
  ' dotfiles-chatgpt "$architecture"
}

install_chatgpt_desktop

install_arch_aur_apps
configure_arch_snapd

# GitDesktop's official Linux .deb registers a native desktop application.
if [[ "$(install_package_manager "$OP_SYSTEM")" == apt ]] &&
  [[ "$(dpkg --print-architecture)" == amd64 ]] &&
  ! dpkg-query -W -f='${db:Status-Abbrev}' git-desktop 2>/dev/null | grep -q '^ii'; then
  # shellcheck disable=SC2016 # The child Bash expands the downloaded installer variables.
  run_install_job "Install GitDesktop" bash -c '
    set -Eeuo pipefail
    deb_file=$(mktemp --suffix=.deb /tmp/gitdesktop.XXXXXX)
    trap '\''rm -f "$deb_file"'\'' EXIT
    chmod 644 "$deb_file"
    deb_url=$(curl -fsSL https://api.github.com/repos/theBGuy/GitDesktop/releases/latest |
      python3 -c "import json,sys; d=json.load(sys.stdin); print(next((a[\"browser_download_url\"] for a in d[\"assets\"] if a[\"name\"].endswith(\"_amd64.deb\")), \"\"))")
    [[ -n "$deb_url" ]] || { printf "No amd64 GitDesktop DEB found.\\n" >&2; exit 1; }
    curl -fL "$deb_url" -o "$deb_file"
    sudo apt-get install -y "$deb_file"
  ' dotfiles-gitdesktop
fi

if [[ "$(install_package_manager "$OP_SYSTEM")" == dnf ]] &&
  [[ "$(uname -m)" == x86_64 ]] &&
  ! command -v gitdesktop >/dev/null 2>&1; then
  # shellcheck disable=SC2016 # The child Bash resolves and installs the latest RPM.
  run_install_job "Install GitDesktop RPM" bash -c '
    set -Eeuo pipefail
    rpm_file=$(mktemp --suffix=.rpm /tmp/gitdesktop.XXXXXX)
    trap '\''rm -f "$rpm_file"'\'' EXIT
    chmod 644 "$rpm_file"
    rpm_url=$(curl -fsSL https://api.github.com/repos/theBGuy/GitDesktop/releases/latest |
      python3 -c "import json,sys; d=json.load(sys.stdin); print(next((a[\"browser_download_url\"] for a in d[\"assets\"] if a[\"name\"].endswith(\"x86_64.rpm\")), \"\"))")
    [[ -n "$rpm_url" ]] || { printf "No x64 GitDesktop RPM found.\\n" >&2; exit 1; }
    curl -fL "$rpm_url" -o "$rpm_file"
    sudo dnf install -y "$rpm_file"
  ' dotfiles-gitdesktop-rpm
fi

# GitDesktop is installed from Flathub (io.github.shiftey.Desktop).
if false && [[ "$OP_SYSTEM" == arch || "$OP_SYSTEM" == nixos ]] &&
  [[ "$(uname -m)" == x86_64 ]] &&
  ! command -v gitdesktop >/dev/null 2>&1; then
  gitdesktop_appimage="$HOME/.local/opt/gitdesktop/GitDesktop.AppImage"
  if [[ ! -x "$gitdesktop_appimage" ]]; then
    # shellcheck disable=SC2016 # The child Bash resolves and installs the latest AppImage.
    run_install_job "Install GitDesktop AppImage" bash -c '
      set -Eeuo pipefail
      appimage_file=$1
      mkdir -p "$(dirname "$appimage_file")"
      release=$(mktemp /tmp/gitdesktop-release.XXXXXX)
      trap '\''rm -f "$release"'\'' EXIT
      curl -fsSL https://api.github.com/repos/theBGuy/GitDesktop/releases/latest -o "$release"
      appimage_url=$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(next((a[\"browser_download_url\"] for a in d[\"assets\"] if a[\"name\"].endswith(\"_amd64.AppImage\")), \"\"))" "$release")
      [[ -n "$appimage_url" ]] || { printf "No x64 GitDesktop AppImage found.\\n" >&2; exit 1; }
      curl -fL "$appimage_url" -o "$appimage_file"
      chmod 755 "$appimage_file"
    ' dotfiles-gitdesktop-appimage "$gitdesktop_appimage"
  fi

  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
  gitdesktop_runner=""
  if [[ "$OP_SYSTEM" == nixos ]]; then
    gitdesktop_runner=$(command -v appimage-run 2>/dev/null || true)
    if [[ -z "$gitdesktop_runner" ]]; then
      logerror "appimage-run não foi encontrado no perfil NixOS."
      exit 1
    fi
    cat > "$HOME/.local/bin/gitdesktop" <<EOF
#!/usr/bin/env bash
exec "$gitdesktop_runner" "$gitdesktop_appimage" "\$@"
EOF
    chmod 755 "$HOME/.local/bin/gitdesktop"
  else
    ln -sf "$gitdesktop_appimage" "$HOME/.local/bin/gitdesktop"
  fi
  cat > "$HOME/.local/share/applications/GitDesktop.desktop" <<EOF
[Desktop Entry]
Name=GitDesktop
Comment=Cliente gráfico para Git
EOF
  if [[ -n "$gitdesktop_runner" ]]; then
    printf 'Exec="%s" "%s" %%U\n' \
      "$gitdesktop_runner" "$gitdesktop_appimage" \
      >> "$HOME/.local/share/applications/GitDesktop.desktop"
  else
    printf 'Exec="%s" %%U\n' "$gitdesktop_appimage" \
      >> "$HOME/.local/share/applications/GitDesktop.desktop"
  fi
  cat >> "$HOME/.local/share/applications/GitDesktop.desktop" <<EOF
TryExec="$gitdesktop_appimage"
Icon=applications-development
Terminal=false
Type=Application
Categories=Development;RevisionControl;
StartupNotify=true
EOF
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
  fi
fi

# Install current upstream Debian packages without adding their repositories.
install_latest_github_deb() {
  local package=$1 label=$2 repository=$3
  if dpkg-query -W -f='${db:Status-Abbrev}' "$package" 2>/dev/null | grep -q '^ii'; then
    logsuccess "$label já instalado; pulando."
    return 0
  fi

  # shellcheck disable=SC2016 # The child Bash resolves the latest release asset.
  run_install_job "Install $label" bash -c '
    set -Eeuo pipefail
    deb_file=$(mktemp --suffix=.deb "/tmp/${2}.XXXXXX")
    trap '\''rm -f "$deb_file"'\'' EXIT
    chmod 644 "$deb_file"
    deb_url=$(curl -fsSL "https://api.github.com/repos/$1/releases/latest" |
      python3 -c "import json,sys; d=json.load(sys.stdin); print(next((a[\"browser_download_url\"] for a in d[\"assets\"] if a[\"name\"].endswith(\".deb\") and \"amd64\" in a[\"name\"]), \"\"))")
    [[ -n "$deb_url" ]] || { printf "No amd64 .deb found for %s\\n" "$1" >&2; exit 1; }
    curl -fL "$deb_url" -o "$deb_file"
    sudo apt-get install -y "$deb_file"
  ' dotfiles-github-deb "$repository" "$package"
}

install_rustdesk() {
  local manager architecture asset_suffix package_suffix package_label
  manager=$(install_package_manager "$OP_SYSTEM") || return $?

  if command -v rustdesk >/dev/null 2>&1; then
    logsuccess "RustDesk já instalado; pulando download."
  else
    case "$(uname -m):$manager" in
      x86_64:apt) architecture=x86_64; asset_suffix="-${architecture}.deb" ;;
      aarch64:apt) architecture=aarch64; asset_suffix="-${architecture}.deb" ;;
      x86_64:dnf) architecture=x86_64; asset_suffix=".${architecture}.rpm" ;;
      aarch64:dnf) architecture=aarch64; asset_suffix=".${architecture}.rpm" ;;
      x86_64:pacman) architecture=x86_64; asset_suffix="-${architecture}.pkg.tar.zst" ;;
      aarch64:pacman) architecture=aarch64; asset_suffix="-${architecture}.pkg.tar.zst" ;;
      *)
        loginfo "RustDesk não tem pacote upstream automatizado para $OP_SYSTEM/$(uname -m); pulando."
        return 0
        ;;
    esac

    case "$manager" in
      apt) package_suffix=.deb; package_label="Install RustDesk DEB" ;;
      dnf) package_suffix=.rpm; package_label="Install RustDesk RPM" ;;
      pacman) package_suffix=.pkg.tar.zst; package_label="Install RustDesk Arch package" ;;
    esac

    # Resolve the current stable package from the official GitHub release API.
    # shellcheck disable=SC2016 # The child Bash resolves the release asset.
    run_install_job "$package_label" bash -c '
      set -Eeuo pipefail
      work_dir=$(mktemp -d /tmp/rustdesk-install.XXXXXX)
      chmod 755 "$work_dir"
      trap '\''rm -rf "$work_dir"'\'' EXIT
      asset_suffix=$1
      package_suffix=$2
      asset_url=$(curl -fsSL https://api.github.com/repos/rustdesk/rustdesk/releases/latest |
        python3 -c "import json,sys; d=json.load(sys.stdin); s=sys.argv[1]; print(next((a[\"browser_download_url\"] for a in d[\"assets\"] if a[\"name\"].endswith(s)), \"\"))" "$asset_suffix")
      [[ -n "$asset_url" ]] || { printf "No RustDesk %s release asset found.\\n" "$asset_suffix" >&2; exit 1; }
      package_file="$work_dir/rustdesk$package_suffix"
      curl -fL "$asset_url" -o "$package_file"
      chmod 644 "$package_file"
      case "$package_suffix" in
        .deb) sudo apt-get install -y "$package_file" ;;
        .rpm) sudo dnf install -y "$package_file" ;;
        .pkg.tar.zst) sudo pacman -U --needed "$package_file" ;;
      esac
    ' dotfiles-rustdesk "$asset_suffix" "$package_suffix"
  fi

  if command -v systemctl >/dev/null 2>&1 &&
    systemctl list-unit-files rustdesk.service --no-legend 2>/dev/null | grep -q rustdesk.service; then
    run_install_job "Enable RustDesk service" sudo systemctl enable --now rustdesk.service
  fi
}

install_rustdesk

if [[ "$OP_SYSTEM" == nixos ]]; then
  loginfo "No NixOS, o app RustDesk foi instalado no perfil do usuário; configure um serviço de sistema se precisar de acesso antes do login."
fi

if [[ "$(install_package_manager "$OP_SYSTEM")" == apt ]] &&
  [[ "$(dpkg --print-architecture)" == amd64 ]]; then
  install_latest_github_deb linuxtoys LinuxToys psygreg/linuxtoys
  install_latest_github_deb winboat WinBoat winboat-org/winboat
fi

# Ghostty is in Arch's package list; Pop!/Ubuntu use native packages when
# available and the Ubuntu-compatible .deb installer on supported releases.
if ! command -v ghostty >/dev/null 2>&1; then
  if [[ "$(install_package_manager "$OP_SYSTEM")" == pacman ]]; then
    install_post_python_packages ghostty
  elif [[ "$(install_package_manager "$OP_SYSTEM")" == apt ]] &&
    apt-cache show ghostty >/dev/null 2>&1; then
    run_install_job "Install Ghostty from APT" sudo apt-get install -y ghostty
  elif [[ "$OP_SYSTEM" == pop || "$OP_SYSTEM" == ubuntu ]] &&
    [[ "${VERSION_ID:-}" == 24.04 || "${VERSION_ID:-}" == 26.04 ]]; then
    # shellcheck disable=SC2016 # The child Bash expands the downloaded installer variables.
    run_install_job "Install Ghostty on Pop!_OS/Ubuntu" bash -c '
      set -Eeuo pipefail
      work_dir=$(mktemp -d /tmp/ghostty-install.XXXXXX)
      chmod 755 "$work_dir"
      trap '\''rm -rf "$work_dir"'\'' EXIT
      installer="$work_dir/install.sh"
      curl -fsSL "$1" -o "$installer"
      cd "$work_dir"
      bash "$installer"
    ' dotfiles-ghostty \
      https://raw.githubusercontent.com/mkasberg/ghostty-ubuntu/HEAD/install.sh
  else
    loginfo "Ghostty indisponível nos canais configurados para $OP_SYSTEM."
  fi
fi

# Zsh and tmux are installed after the Python toolchain with the Git tools.
install_post_python_packages zsh tmux

# Zsh.
if ! command -v zsh >/dev/null 2>&1; then
  loginfo "Zsh indisponível; pulando a troca do shell padrão."
else
  zsh_path=$(command -v zsh)

  if [[ "$OP_SYSTEM" == lfs ]] && ! grep -Fxq "$zsh_path" /etc/shells; then
    printf '%s\n' "$zsh_path" |
      run_install_privileged "$OP_SYSTEM" tee -a /etc/shells >/dev/null
  fi

  if [[ "$OP_SYSTEM" == nixos ]]; then
    loginfo "No NixOS, defina users.users.<usuário>.shell = pkgs.zsh na configuração do sistema para tornar Zsh o shell de login."
  else
    current_shell=$(getent passwd "$(id -un)" | cut -d: -f7)

    if [[ "$current_shell" != "$zsh_path" ]]; then
      if run_install_job "Set Zsh as the default login shell" \
        run_install_privileged "$OP_SYSTEM" chsh -s "$zsh_path" "$(id -un)"; then
        logsuccess "Zsh definido como shell de login."
      else
        loginfo "Não foi possível definir Zsh como shell de login; o restante das configurações continuará."
      fi
    fi
  fi
fi

# Oh My Zsh and plugins.
ZSH_CUSTOM=${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}
if command -v zsh >/dev/null 2>&1; then
  loginfo "Configurando Oh My Zsh..."

  if [[ ! -d "$HOME/.oh-my-zsh" ]]; then
    run_remote_script /bin/sh \
      https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh \
      "" --unattended
  else
    loginfo "Oh My Zsh já está instalado."
  fi

  mkdir -p "$ZSH_CUSTOM/plugins"

  loginfo "Instalando plugins do Zsh..."

  if command -v git >/dev/null 2>&1; then
    if [[ ! -d "$ZSH_CUSTOM/plugins/zsh-autosuggestions" ]]; then
      run_install_job "Clone zsh-autosuggestions" git clone \
        https://github.com/zsh-users/zsh-autosuggestions \
        "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
    fi

    if [[ ! -d "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting" ]]; then
      run_install_job "Clone zsh-syntax-highlighting" git clone \
        https://github.com/zsh-users/zsh-syntax-highlighting.git \
        "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting"
    fi
  else
    loginfo "Git indisponível; pulando clones dos plugins do Zsh."
  fi
else
  loginfo "Zsh indisponível; pulando Oh My Zsh e seus plugins."
fi

# Configuration symlinks.
loginfo "Criando links de configuração..."

configure_local_ai() {
  [[ "$LOCAL_AI_CHOICE" == configure ]] || return 0
  if ! command -v llama-server >/dev/null 2>&1; then
    case "$OP_SYSTEM" in
      arch)
        run_install_job "Install llama.cpp" sudo pacman -S --needed llama.cpp || return $?
        ;;
      ubuntu|pop|debian)
        if apt-cache show llama-cpp >/dev/null 2>&1; then
          run_install_job "Install llama.cpp" sudo apt-get install -y llama-cpp || return $?
        else
          loginfo "llama.cpp não está disponível no APT desta distribuição; pulando IA local."
          return 0
        fi
        ;;
      *)
        loginfo "Nenhum pacote llama.cpp suportado para esta distribuição; pulando IA local."
        return 0
        ;;
    esac
  fi
  mkdir -p "$HOME/ai/config" "$HOME/ai/models" "$HOME/ai/logs" "$HOME/ai/run"
  if [[ ! -f "$HOME/ai/config/server.conf" ]]; then
    umask 077
    printf 'MODEL="%s"\nMODEL_ALIAS="qwen-local"\nHOST="127.0.0.1"\nPORT="8080"\nCONTEXT="2048"\nTHREADS="%s"\nBATCH="128"\nGPU_LAYERS="0"\n' \
      "$HOME/ai/models/qwen2.5-1.5b-instruct-q4_k_m.gguf" "$(nproc 2>/dev/null || printf 4)" \
      >"$HOME/ai/config/server.conf"
    umask 022
  fi
  logsuccess "llama.cpp instalado; configuração criada em ~/ai/config/server.conf."
  loginfo "Baixe um modelo GGUF para ~/ai/models e use llama-server com essa configuração."
}

configure_local_ai

mkdir -p "$HOME/.config"
mkdir -p "$HOME/.config/dotfiles"
dotfiles_path_tmp="$HOME/.config/dotfiles/repo-path.tmp"
printf '%s\n' "$REPO_DIR" > "$dotfiles_path_tmp"
mv "$dotfiles_path_tmp" "$HOME/.config/dotfiles/repo-path"

backup_and_link "$REPO_DIR/zsh/.zshrc" "$HOME/.zshrc"
backup_and_link "$REPO_DIR/zsh/.zprofile" "$HOME/.zprofile"
backup_and_link "$REPO_DIR/zsh/.zshenv" "$HOME/.zshenv"

backup_and_link \
  "$REPO_DIR/zsh/config/omtheme.zsh-theme" \
  "$ZSH_CUSTOM/themes/omtheme.zsh-theme"

backup_and_link "$REPO_DIR/git/.gitconfig" "$HOME/.gitconfig"

# Git identity.
GIT_LOCAL="$HOME/.gitconfig.local"

if git config -f "$GIT_LOCAL" user.name >/dev/null 2>&1; then
  loginfo "Identidade local do Git já configurada."

elif [[ -t 0 ]]; then
  loginfo "Configure a identidade usada nos seus commits:"

  read -r -p "  Nome   (git user.name): " GIT_USER_NAME
  read -r -p "  E-mail (git user.email): " GIT_USER_EMAIL

  if [[ -n "$GIT_USER_NAME" && -n "$GIT_USER_EMAIL" ]]; then
    git config -f "$GIT_LOCAL" user.name "$GIT_USER_NAME"
    git config -f "$GIT_LOCAL" user.email "$GIT_USER_EMAIL"

    logsuccess "Identidade salva em ~/.gitconfig.local."
  else
    loginfo "Identidade vazia; configure posteriormente."
  fi
else
  loginfo "Sessão não interativa; configure ~/.gitconfig.local posteriormente."
fi

# Git hooks. Invoke through Bash because this checkout may be on NTFS,
# where executable mode bits are not preserved.
loginfo "Configurando Git hooks..."

bash "$REPO_DIR/scripts/setup_git_hooks"

# Other configurations.
backup_and_link "$REPO_DIR/tmux/.tmux.conf" "$HOME/.tmux.conf"
backup_and_link "$REPO_DIR/scripts/toggle-umbriel-shift-wheel" \
  "$HOME/.local/bin/toggle-umbriel-shift-wheel"
ghostty_config_dir="$HOME/.config/ghostty"
if [[ -L "$ghostty_config_dir" ]]; then
  relative_ghostty_dir=${ghostty_config_dir#"$HOME"/}
  archived_ghostty_dir="$BACKUP_DIR/$relative_ghostty_dir"
  mkdir -p "$(dirname "$archived_ghostty_dir")"
  if [[ -e "$ghostty_config_dir.bak" || -L "$ghostty_config_dir.bak" ]]; then
    mkdir -p "$(dirname "$archived_ghostty_dir.bak")"
    mv -- "$ghostty_config_dir.bak" "$archived_ghostty_dir.bak"
  fi
  cp -a -- "$ghostty_config_dir" "$ghostty_config_dir.bak"
  mv -- "$ghostty_config_dir" "$archived_ghostty_dir"
  mkdir -p "$ghostty_config_dir"
  loginfo "Backup .bak criado: $ghostty_config_dir.bak"
fi
mkdir -p "$ghostty_config_dir/themes"
backup_and_link "$REPO_DIR/ghostty/config" "$ghostty_config_dir/config"
if [[ "$OP_SYSTEM" == arch && -x /usr/bin/ghostty ]]; then
  backup_and_link "$REPO_DIR/ghostty/launcher" "$HOME/.local/bin/ghostty"
fi
backup_and_link "$REPO_DIR/desktop/xdg-terminals.list" \
  "${XDG_CONFIG_HOME:-$HOME/.config}/xdg-terminals.list"
for ghostty_theme in "$REPO_DIR"/ghostty/themes/*; do
  [[ -f "$ghostty_theme" ]] || continue
  [[ "${ghostty_theme##*/}" == noctalia ]] && continue
  backup_and_link "$ghostty_theme" "$ghostty_config_dir/themes/${ghostty_theme##*/}"
done
backup_and_link "$REPO_DIR/fastfetch" "$HOME/.config/fastfetch"

if [[ "$OP_SYSTEM" == arch ]]; then
  if [[ "$ARCH_DESKTOP_CHOICE" == keep ]]; then
    run_install_job "Install Min Symbols without configuring Noctalia" \
      bash "$REPO_DIR/themes/min-symbols/install.sh" --link --no-noctalia
  else
    run_install_job "Install Min Symbols theme and Arch desktop defaults" \
      bash "$REPO_DIR/themes/min-symbols/install.sh" --link \
      --compositor "$ARCH_DESKTOP_CHOICE"
  fi
  if [[ "$ARCH_DESKTOP_CHOICE" != keep ]] && command -v noctalia >/dev/null 2>&1; then
    if noctalia msg config-reload >/dev/null 2>&1 &&
      noctalia msg templates-apply >/dev/null 2>&1; then
      logsuccess "Templates Min Symbols aplicados pelo Noctalia."
    else
      loginfo "Noctalia não está ativo; depois de iniciar a sessão, aplique com: noctalia msg templates-apply"
    fi
  fi
fi

if [[ "$OP_SYSTEM" == nixos ]]; then
  mkdir -p "$HOME/.config/environment.d"
  backup_and_link \
    "$REPO_DIR/desktop/nix-profile-environment.conf" \
    "$HOME/.config/environment.d/10-dotfiles-nix-profile.conf"
  loginfo "Os apps dos perfis Nix aparecerão no menu após iniciar uma nova sessão gráfica."
fi

# Desktop applications distributed through Flathub and COSMIC applets.
if command -v flatpak >/dev/null 2>&1; then
  loginfo "Configurando Flathub e aplicativos gráficos..."

  run_install_job "Configure Flathub" flatpak remote-add --user --if-not-exists flathub \
    https://flathub.org/repo/flathub.flatpakrepo

  if flatpak remotes --columns=name | grep -Fxq flathub; then
    for flatpak_app in "${flatpak_apps[@]}"; do
      if flatpak list --app --columns=application 2>/dev/null | grep -Fxq "$flatpak_app"; then
        logsuccess "$flatpak_app já instalado; pulando."
      else
        run_install_job "Install Flatpak $flatpak_app" \
          flatpak install --user --noninteractive --assumeyes \
          flathub "$flatpak_app"
      fi
    done

    # Migrate the old GitDesktop AppImage installation to the Flathub app.
    if flatpak_app_is_installed io.github.shiftey.Desktop; then
      rm -f "$HOME/.local/opt/gitdesktop/GitDesktop.AppImage" \
        "$HOME/.local/bin/gitdesktop" \
        "$HOME/.local/share/applications/GitDesktop.desktop"
      rmdir "$HOME/.local/opt/gitdesktop" 2>/dev/null || true
      logsuccess "GitHub Desktop migrado para o Flatpak; AppImage antigo removido."
    fi

  else
    loginfo "Flathub ausente; pulando instalação dos aplicativos Flatpak."
  fi

  if [[ ${#cosmic_flatpak_apps[@]} -gt 0 ]]; then
    run_install_job "Configure COSMIC Flatpak repository" \
      flatpak remote-add --user --if-not-exists cosmic \
      https://apt.pop-os.org/cosmic/cosmic.flatpakrepo
  fi

  if [[ ${#cosmic_flatpak_apps[@]} -gt 0 ]] &&
    flatpak remotes --columns=name | grep -Fxq cosmic; then
    for flatpak_app in "${cosmic_flatpak_apps[@]}"; do
      if flatpak list --app --columns=application 2>/dev/null | grep -Fxq "$flatpak_app"; then
        logsuccess "$flatpak_app já instalado; pulando."
      else
        run_install_job "Install COSMIC applet $flatpak_app" \
          flatpak install --user --noninteractive --assumeyes \
          cosmic "$flatpak_app"
      fi
    done
  elif [[ ${#cosmic_flatpak_apps[@]} -gt 0 ]]; then
    loginfo "Repositório COSMIC ausente; pulando applets COSMIC."
  fi

  add_install_path "$HOME/.local/share/flatpak/exports/bin"

  if [[ ${#artcraft_flatpak_apps[@]} -gt 0 ]]; then
    run_install_job "Configure ArtCraft Flatpak repository" \
      flatpak remote-add --user --if-not-exists artcraft-oci \
      https://getartcraft.com/artcraft-oci.flatpakrepo
    if flatpak remotes --columns=name | grep -Fxq artcraft-oci; then
      for flatpak_app in "${artcraft_flatpak_apps[@]}"; do
        if flatpak_app_is_installed "$flatpak_app"; then
          logsuccess "$flatpak_app já instalado; pulando."
        else
          run_install_job "Install ArtCraft Flatpak $flatpak_app" \
            flatpak install --user --noninteractive --assumeyes \
            artcraft-oci "$flatpak_app"
        fi
      done
    fi
  fi
elif [[ "$OP_SYSTEM" == nixos ]]; then
  loginfo "No NixOS, Flatpak só será instalado quando services.flatpak.enable estiver ativado na configuração declarativa."
fi

# Keep both virtual keyboards discoverable in the application menu.
if command -v onboard >/dev/null 2>&1; then
  applications_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  mkdir -p "$applications_dir"
  backup_and_link \
    "$REPO_DIR/applications/onboard-toggle.desktop" \
    "$applications_dir/onboard-toggle.desktop"
fi
if command -v wvkbd-mobintl >/dev/null 2>&1; then
  applications_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  mkdir -p "$applications_dir"
  backup_and_link \
    "$REPO_DIR/applications/wvkbd.desktop" \
    "$applications_dir/wvkbd.desktop"
fi

# Final verification.
loginfo "Verificando a instalação..."

if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" && -z "$python_failure" ]]; then

  for development_tool in python pyright ruff; do
    if [[ ! -x "$REPO_DIR/.venv/bin/$development_tool" ]]; then
      logerror "Development tool not found: $REPO_DIR/.venv/bin/$development_tool"
      exit 1
    fi
  done
fi

for required_command in "${required_commands[@]}"; do
  if ! preflight_has_command "$required_command"; then
    logerror "Comando obrigatório não encontrado: $required_command"
    exit 1
  fi
done

# Symlink verification.
required_links=(
  "$HOME/.zshrc"
  "$HOME/.zprofile"
  "$HOME/.zshenv"
  "$HOME/.gitconfig"
  "$HOME/.tmux.conf"
  "$HOME/.config/ghostty/config"
  "$HOME/.config/fastfetch"
)
if [[ "$OP_SYSTEM" == arch ]]; then
  case "$ARCH_DESKTOP_CHOICE" in
    niri)
      required_links+=(
        "$HOME/.config/niri/config.kdl"
        "$HOME/.config/noctalia/config.toml"
        "$HOME/.config/xdg-desktop-portal/niri-portals.conf"
      )
      ;;
    umbriel)
      required_links+=(
        "$HOME/.config/umbriel/config.toml"
        "$HOME/.config/noctalia/config.toml"
        "$HOME/.config/xdg-desktop-portal/umbriel-portals.conf"
      )
      ;;
  esac
fi

for required_link in "${required_links[@]}"; do
  if [[ ! -L "$required_link" ]]; then
    logerror "Link obrigatório não encontrado: $required_link"
    exit 1
  fi
done

configure_default_desktop_apps

# Final status.
if [[ -n "$python_failure" ]]; then
  logerror "Instalação parcialmente concluída."
  loginfo "Corrija a configuração Python e execute novamente."
  exit 1
fi

printf '\n%s\n' \
  "Instalação automática concluída." \
  "Abra um novo terminal para carregar o Zsh e os novos caminhos."

if [[ -d "$BACKUP_DIR" ]]; then
  loginfo "Backups salvos em $BACKUP_DIR"
fi

logsuccess "Instalação concluída."
