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
skipped_install_jobs=""
LAST_INSTALL_JOB_SKIPPED=0

export BUN_INSTALL="$HOME/.bun"
export PNPM_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/pnpm"
export GOPATH="${GOPATH:-$HOME/go}"
export PATH="$HOME/.local/share/go/bin:$GOPATH/bin:$HOME/.cargo/bin:$REPO_DIR/scripts:$BUN_INSTALL/bin:$PNPM_HOME:$HOME/.local/bin:$HOME/.pyenv/bin:$HOME/.pyenv/shims:$HOME/.local/share/flatpak/exports/bin:$PATH"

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
  LAST_INSTALL_JOB_SKIPPED=0

  if declare -F sudo >/dev/null 2>&1; then
    export -f sudo
  fi
  if declare -F run_install_privileged >/dev/null 2>&1; then
    export -f run_install_privileged
  fi
  if "$REPO_DIR/scripts/dotjob" run "$label" -- "$@"; then
    return 0
  else
    status=$?
  fi

  if (( status == 125 )); then
    skipped_install_jobs+="${skipped_install_jobs:+$'\n'}$label"
    LAST_INSTALL_JOB_SKIPPED=1
    return 0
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

    mkdir -p "$(dirname "$backup_target")"
    mv "$target" "$backup_target"

    loginfo "Backup criado: $backup_target"
  fi

  ln -s "$source" "$target"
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

# Build the inventory once, before package installation, and reuse it during
# final verification. This makes the initial report match the actual toolchain.
required_commands=(
  git gh zsh tmux python3 fastfetch fd fzf bat shellcheck ffmpeg
)
if [[ "$OP_SYSTEM" != lfs ]]; then
  required_commands+=(vlc)
fi
if [[ "$(install_package_manager "$OP_SYSTEM")" == apt ]]; then
  required_commands+=(nethogs sensors-detect podman podman-compose xfreerdp3 protoc rsvg-convert)
fi
if [[ "$(install_package_manager "$OP_SYSTEM")" == apt ||
  "$(install_package_manager "$OP_SYSTEM")" == dnf ||
  "$(install_package_manager "$OP_SYSTEM")" == pacman ]]; then
  required_commands+=(ssh sshd tailscale bluetoothctl blueman-applet)
  case "$(uname -m)" in
    x86_64|aarch64) required_commands+=(rustdesk) ;;
  esac
fi
if [[ "$OP_SYSTEM" == pop || "$OP_SYSTEM" == ubuntu ]]; then
  required_commands+=(onboard wvkbd-mobintl)
  case "$(dpkg --print-architecture)" in
    amd64|arm64) required_commands+=(claude-desktop) ;;
  esac
fi
if [[ "$OP_SYSTEM" == lfs ]]; then
  required_commands+=(brew)
elif [[ "$OP_SYSTEM" != alpine ]]; then
  required_commands+=(pyenv)
fi
if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" ]]; then
  required_commands+=(node npm pnpm prettier bun claude omniroute wrangler vercel uv pyright ruff ty scons pre-commit)
  required_commands+=(go gofmt rustup rustc cargo rustfmt rust-analyzer gitleaks)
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
    node|npm)
      local candidate
      for candidate in "$HOME"/.nvm/versions/node/*/bin/"$name"; do
        [[ -x "$candidate" ]] && return 0
      done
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
  io.missioncenter.MissionCenter
  com.github.hluk.copyq
  it.mijorus.gearlever
  io.podman_desktop.PodmanDesktop
  io.github.flattool.Warehouse
  com.github.tchx84.Flatseal
  md.obsidian.Obsidian
  org.kde.dolphin
)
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
for flatpak_app in "${cosmic_flatpak_apps[@]}"; do
  if command -v flatpak >/dev/null 2>&1 &&
    flatpak list --app --columns=application 2>/dev/null | grep -Fxq "$flatpak_app"; then
    logsuccess "$flatpak_app: já instalado"
  else
    loginfo "$flatpak_app: pendente (COSMIC Flatpak)"
  fi
done

if dpkg-query -W -f='${db:Status-Abbrev}' git-desktop 2>/dev/null | grep -q '^ii'; then
  logsuccess "GitDesktop: já instalado"
else
  loginfo "GitDesktop: pendente"
fi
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
if command -v ghostty >/dev/null 2>&1; then
  logsuccess "Ghostty: já instalado"
else
  loginfo "Ghostty: pendente"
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
  if (( LAST_INSTALL_JOB_SKIPPED )); then
    loginfo "Repositório do Claude Desktop pulado; instalação do app também será pulada."
    return 0
  fi

  run_install_job "APT index update for Claude Desktop" sudo apt-get update
  if (( LAST_INSTALL_JOB_SKIPPED )); then
    loginfo "Atualização APT do Claude Desktop pulada; instalação do app também será pulada."
    return 0
  fi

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

  if command -v tailscale >/dev/null 2>&1 && command -v systemctl >/dev/null 2>&1; then
    run_install_job "Enable Tailscale service" sudo systemctl enable --now tailscaled.service
    if ! tailscale status >/dev/null 2>&1; then
      loginfo "Para autenticar este computador no tailnet, execute: sudo tailscale up"
    fi
  fi
}

install_tailscale

# Keep SSH available over the private Tailscale network after reboot.
if command -v systemctl >/dev/null 2>&1; then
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

# Bun, Claude Code and OmniRoute.
if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" ]]; then

  if [[ ! -x "$BUN_INSTALL/bin/bun" ]]; then
    loginfo "Instalando Bun..."
    run_remote_script /bin/bash https://bun.com/install
  fi

  if [[ -x "$BUN_INSTALL/bin/bun" ]]; then
    add_install_path "$BUN_INSTALL/bin"

    if [[ ! -x "$BUN_INSTALL/bin/pnpm" && ! -x "$PNPM_HOME/pnpm" ]]; then
      run_install_job "Install pnpm with Bun" "$BUN_INSTALL/bin/bun" \
        add --global pnpm
      add_install_path "$BUN_INSTALL/bin" "$PNPM_HOME"
    fi

    if [[ ! -x "$BUN_INSTALL/bin/prettier" ]]; then
      run_install_job "Install Prettier with Bun" "$BUN_INSTALL/bin/bun" \
        add --global prettier
      add_install_path "$BUN_INSTALL/bin"
    fi

    if [[ ! -x "$BUN_INSTALL/bin/claude" ]]; then
      loginfo "Instalando Claude Code CLI..."

      run_install_job "Install Claude Code with Bun" \
        "$BUN_INSTALL/bin/bun" add --global @anthropic-ai/claude-code
      add_install_path "$BUN_INSTALL/bin" "$HOME/.local/bin"
    fi

    if [[ ! -x "$BUN_INSTALL/bin/omniroute" ]]; then
      loginfo "Instalando OmniRoute CLI..."

      run_install_job "Install OmniRoute with Bun" \
        "$BUN_INSTALL/bin/bun" add --global omniroute@latest
      add_install_path "$BUN_INSTALL/bin" "$HOME/.local/bin"
    fi

    if [[ ! -x "$BUN_INSTALL/bin/wrangler" ]]; then
      run_install_job "Install Cloudflare Wrangler with Bun" \
        "$BUN_INSTALL/bin/bun" add --global wrangler
      add_install_path "$BUN_INSTALL/bin"
    fi

    if [[ ! -x "$BUN_INSTALL/bin/vercel" ]]; then
      run_install_job "Install Vercel CLI with Bun" \
        "$BUN_INSTALL/bin/bun" add --global vercel
      add_install_path "$BUN_INSTALL/bin"
    fi
  else
    loginfo "Bun indisponível; pulando ferramentas globais do Bun."
  fi
fi

# OmniRoute's own command creates its tray-mode login entry for graphical
# sessions. Keep this optional so CLI/configuration failures do not block setup.
if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" ]] &&
  command -v omniroute >/dev/null 2>&1; then
  if [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
    if run_install_job "Enable OmniRoute tray autostart" \
      omniroute autostart enable; then
      if (( LAST_INSTALL_JOB_SKIPPED )); then
        loginfo "Configuração de inicialização do OmniRoute foi pulada."
      else
        logsuccess "OmniRoute iniciará na bandeja ao entrar na sessão gráfica."
      fi
    else
      loginfo "Não foi possível configurar o tray do OmniRoute; continuando."
    fi
  else
    loginfo "Sem sessão gráfica; pulando a inicialização do OmniRoute na bandeja."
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
  loginfo "Configurando a toolchain Go..."
  install_go_toolchain

  loginfo "Configurando a toolchain Rust para desenvolvimento..."
  install_rust_toolchain

  loginfo "Instalando Gitleaks globalmente..."
  install_gitleaks
fi

# Git is a bootstrap dependency for NVM/pyenv; install gh and the terminal/
# desktop tools after Python, then configure Git below.
install_post_python_packages() {
  local manager requested package
  local -a packages=()
  manager=$(install_package_manager "$OP_SYSTEM") || return $?

  case "$manager" in
    apt|dnf|pacman|apk|linuxbrew) ;;
    *) logerror "Gerenciador não suportado para ferramentas pós-Python: $manager"; return 1 ;;
  esac

  for requested in "$@"; do
    case "$requested:$manager" in
      gh:pacman|gh:apk) package=github-cli ;;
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

install_post_python_packages gh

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
    curl -fsSL "$1" -o "$deb_file"
    sudo apt-get install -y "$deb_file"
  ' dotfiles-gitdesktop \
    https://github.com/theBGuy/GitDesktop/releases/download/v0.13.8/GitDesktop_0.13.8_amd64.deb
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

  current_shell=$(getent passwd "$(id -un)" | cut -d: -f7)

  if [[ "$current_shell" != "$zsh_path" ]]; then
    run_install_privileged "$OP_SYSTEM" chsh -s "$zsh_path" "$(id -un)"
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
backup_and_link "$REPO_DIR/ghostty" "$HOME/.config/ghostty"
backup_and_link "$REPO_DIR/fastfetch" "$HOME/.config/fastfetch"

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
      if [[ -n "$skipped_install_jobs" ]]; then
        loginfo "Development tool missing after skipped job: $REPO_DIR/.venv/bin/$development_tool"
      else
        logerror "Development tool not found: $REPO_DIR/.venv/bin/$development_tool"
        exit 1
      fi
    fi
  done
fi

for required_command in "${required_commands[@]}"; do
  if ! preflight_has_command "$required_command"; then
    if [[ -n "$skipped_install_jobs" ]]; then
      loginfo "Comando ausente após job pulado: $required_command"
    else
      logerror "Comando obrigatório não encontrado: $required_command"
      exit 1
    fi
  fi
done

# Symlink verification.
required_links=(
  "$HOME/.zshrc"
  "$HOME/.zprofile"
  "$HOME/.zshenv"
  "$HOME/.gitconfig"
  "$HOME/.tmux.conf"
  "$HOME/.config/ghostty"
  "$HOME/.config/fastfetch"
)

for required_link in "${required_links[@]}"; do
  if [[ ! -L "$required_link" ]]; then
    logerror "Link obrigatório não encontrado: $required_link"
    exit 1
  fi
done

# Prefer the requested desktop applications for the current user. Keep these
# associations late so applications installed by this run are discoverable.
configure_default_desktop_apps() {
  local code_desktop="" vlc_desktop="" figcraft_desktop="" figcraft_desktop_file=""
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
  local -a vlc_candidates=(vlc.desktop org.videolan.VLC.desktop)
  local -a figcraft_candidates=(ai.storyteller.figcraft.desktop)

  if ! command -v xdg-mime >/dev/null 2>&1; then
    loginfo "xdg-mime indisponível; pulando aplicativos padrão."
    return 0
  fi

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
    loginfo "Definindo VLC como padrão para imagens, áudio e vídeo..."
    if [[ -r /usr/share/mime/types ]]; then
      while IFS= read -r mime_type; do
        case "$mime_type" in
          image/*|audio/*|video/*)
            xdg-mime default "$vlc_desktop" "$mime_type" >/dev/null 2>&1 || true
            ;;
        esac
      done < /usr/share/mime/types
    fi
    logsuccess "VLC será o padrão para imagens, áudio e vídeo."
  else
    loginfo "VLC não encontrado; mantendo o padrão atual para mídia."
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

configure_default_desktop_apps

# Final status.
if [[ -n "$python_failure" ]]; then
  logerror "Instalação parcialmente concluída."
  loginfo "Corrija a configuração Python e execute novamente."
  exit 1
fi

if [[ -n "$skipped_install_jobs" ]]; then
  loginfo "Instalação concluída com etapas puladas:"
  while IFS= read -r skipped_job; do
    [[ -n "$skipped_job" ]] && loginfo "  - $skipped_job"
  done <<< "$skipped_install_jobs"
fi

if [[ -n "$skipped_install_jobs" ]]; then
  printf '\n%s\n' \
    "Instalação concluída com etapas ignoradas." \
    "Confira os itens pulados e os comandos ausentes nos logs acima."
else
  printf '\n%s\n' \
    "Instalação automática concluída." \
    "Abra um novo terminal para carregar o Zsh e os novos caminhos."
fi

if [[ -d "$BACKUP_DIR" ]]; then
  loginfo "Backups salvos em $BACKUP_DIR"
fi

logsuccess "Instalação concluída."
