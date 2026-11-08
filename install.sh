#!/usr/bin/env bash

set -Eeuo pipefail

# Never install user dotfiles as root.
if (( EUID == 0 )); then
  printf '%s\n' \
    'Erro: execute este instalador sem sudo (./install.sh).' \
    'O próprio script solicitará sudo quando necessário.' >&2
  exit 1
fi

REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BACKUP_DIR="$HOME/.dotfiles-backups/$(date '+%Y%m%d-%H%M%S')"
readonly REPO_DIR BACKUP_DIR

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
export PATH="$REPO_DIR/scripts:$BUN_INSTALL/bin:$PNPM_HOME:$HOME/.local/bin:$HOME/.pyenv/bin:$HOME/.pyenv/shims:$HOME/.cargo/bin:$HOME/.local/share/flatpak/exports/bin:$PATH"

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

if [[ ! -d "$REPO_DIR/scripts/lib" ]]; then
  logerror "Estrutura do repositório inválida: $REPO_DIR"
  exit 1
fi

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
  git gh zsh tmux python3 fastfetch fd fzf bat shellcheck
)
if [[ "$OP_SYSTEM" == lfs ]]; then
  required_commands+=(brew)
elif [[ "$OP_SYSTEM" != alpine ]]; then
  required_commands+=(pyenv)
fi
if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != "1" ]]; then
  required_commands+=(node npm pnpm prettier bun claude omniroute uv pyright ruff ty scons pre-commit)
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

flatpak_apps=(io.missioncenter.MissionCenter com.github.hluk.copyq)
for flatpak_app in "${flatpak_apps[@]}"; do
  if command -v flatpak >/dev/null 2>&1 &&
    flatpak list --app --columns=application 2>/dev/null | grep -Fxq "$flatpak_app"; then
    logsuccess "$flatpak_app: já instalado"
  else
    loginfo "$flatpak_app: pendente (Flatpak)"
  fi
done

if dpkg-query -W -f='${db:Status-Abbrev}' git-desktop 2>/dev/null | grep -q '^ii'; then
  logsuccess "GitDesktop: já instalado"
else
  loginfo "GitDesktop: pendente"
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
install_apt_platform_packages() {
  local packages=(
    ca-certificates
    curl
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
    flatpak
    locales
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
  logsuccess "Python setup completed."
else
  python_status=$?

  python_failure="Python: $PYTHON_SETUP_STEP (exit $python_status)."

  logerror "$python_failure"
  loginfo "Continuando instalação das demais ferramentas."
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

# Desktop applications distributed through Flathub.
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

  add_install_path "$HOME/.local/share/flatpak/exports/bin"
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
