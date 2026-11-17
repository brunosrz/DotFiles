#!/usr/bin/env bash
# Source-only Python setup for install.sh. On failure, return the original status
# and leave PYTHON_SETUP_STEP describing the failed operation for the final report.
# The caller supplies logging, run_remote_script and require_new_toolchain_dir.
# shellcheck disable=SC2034 # PYTHON_SETUP_STEP is consumed by install.sh.

install_uv_tool_if_missing() {
  local package=$1 interpreter=${2:-} binary
  local -a binaries=()

  case "$package" in
    pip-check-reqs) binaries=(pip-missing-reqs pip-extra-reqs) ;;
    tavily-cli) binaries=(tavily) ;;
    *) binaries=("$package") ;;
  esac

  if (( ${#binaries[@]} )) && command -v "${binaries[0]}" >/dev/null 2>&1; then
    local all_present=1
    for binary in "${binaries[@]}"; do
      command -v "$binary" >/dev/null 2>&1 || all_present=0
    done
    if (( all_present )); then
      logsuccess "Ferramenta Python $package já instalada; pulando."
      return 0
    fi
  fi

  if [[ -n "$interpreter" ]]; then
    run_install_job "Install Python tool $package" \
      uv tool install "$package" --python "$interpreter" --no-python-downloads
  else
    run_install_job "Install Python tool $package" uv tool install "$package"
  fi
}

configure_install_python() {
  local python_version pyenv_init tool python_path
  # This function is called in an if: Bash disables errexit throughout its body.
  # Every required operation must therefore propagate failure explicitly.
  if [[ "${OP_SYSTEM:-}" == nixos ]]; then
    local -a missing_nix_python_packages=()
    PYTHON_SETUP_STEP="Install Nix Python tools"
    command -v uv >/dev/null 2>&1 || missing_nix_python_packages+=(uv)
    command -v python3 >/dev/null 2>&1 || missing_nix_python_packages+=(python3)
    if (( ${#missing_nix_python_packages[@]} )); then
      nix_profile_install_packages "${missing_nix_python_packages[@]}" || return $?
    fi
    [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != 1 ]] || return 0

    PYTHON_SETUP_STEP="Install managed Python 3.14 with uv"
    if ! uv python list --only-installed 2>/dev/null | grep -q '^cpython-3\.14'; then
      run_install_job "Install Python 3.14 with uv" uv python install 3.14 || return $?
    fi
    python_path=$(uv python find 3.14) || return $?

    for tool in pre-commit pyright mypy ruff ty deptry pip-check-reqs scons tavily-cli; do
      PYTHON_SETUP_STEP="Install $tool with uv"
      install_uv_tool_if_missing "$tool" "$python_path" || return $?
    done

    PYTHON_SETUP_STEP="Sync the dotfiles development environment"
    loginfo "Syncing the dotfiles development environment from uv.lock..."
    run_install_job "Sync Python project environment" \
      env UV_PROJECT_ENVIRONMENT="$REPO_DIR/.venv" uv sync \
      --project "$REPO_DIR" --locked --python "$python_path" || return $?
    return 0
  fi

  if [[ "${OP_SYSTEM:-}" == alpine || "${OP_SYSTEM:-}" == lfs ]]; then
    PYTHON_SETUP_STEP="Use system Python"
    [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" != 1 ]] || return 0
    loginfo "$OP_SYSTEM: keeping system Python; OM_PYTHON_VERSION does not replace it."
    if [[ "$OP_SYSTEM" == lfs ]]; then
      # updateall uses uv self update, which requires the standalone installation.
      PYTHON_SETUP_STEP="Remove Homebrew uv"
      if brew list --formula uv > /dev/null 2>&1; then
        run_install_job "Remove Homebrew uv" brew uninstall uv || return $?
      fi
      export PATH="$HOME/.local/bin:$PATH"
      PYTHON_SETUP_STEP="Install standalone uv"
      if [[ ! -x "$HOME/.local/bin/uv" ]]; then
        UV_INSTALL_DIR="$HOME/.local/bin" run_remote_script /bin/sh \
          https://astral.sh/uv/install.sh || return $?
      fi
    fi
    for tool in pre-commit pyright mypy ruff ty deptry pip-check-reqs scons tavily-cli; do
      PYTHON_SETUP_STEP="Install $tool with uv"
      install_uv_tool_if_missing "$tool" /usr/bin/python3 || return $?
    done
    PYTHON_SETUP_STEP="Sync the dotfiles development environment"
    run_install_job "Sync Python project environment" \
      env UV_PROJECT_ENVIRONMENT="$REPO_DIR/.venv" uv sync \
      --project "$REPO_DIR" --locked --python /usr/bin/python3 \
      --no-python-downloads || return $?
    return 0
  fi

  PYTHON_SETUP_STEP="Install pyenv"
  if ! command -v pyenv > /dev/null 2>&1; then
    loginfo "Instalando pyenv..."
    require_new_toolchain_dir "$HOME/.pyenv" || return $?
    run_remote_script /bin/bash https://pyenv.run || return $?
  fi
  command -v pyenv >/dev/null 2>&1 || {
    logerror "pyenv não ficou disponível após a instalação."
    return 127
  }

  PYTHON_SETUP_STEP="Install uv"
  if ! command -v uv > /dev/null 2>&1; then
    loginfo "Instalando uv..."
    run_remote_script /bin/sh https://astral.sh/uv/install.sh || return $?
  fi
  command -v uv >/dev/null 2>&1 || {
    logerror "uv não ficou disponível após a instalação."
    return 127
  }

  if [[ "${OM_INSTALL_SKIP_TOOLCHAINS:-0}" == "1" ]]; then
    return 0
  fi

  loginfo "Configurando Python..."
  export PYENV_ROOT="$HOME/.pyenv"
  export PATH="$PYENV_ROOT/bin:$PYENV_ROOT/shims:$HOME/.local/bin:$PATH"
  PYTHON_SETUP_STEP="Initialize pyenv"
  pyenv_init=$(pyenv init -) || return $?
  eval "$pyenv_init" || return $?
  python_version=${OM_PYTHON_VERSION:-}
  PYTHON_SETUP_STEP="Find a stable Python 3.14 release"
  if [[ -z "$python_version" ]]; then
    python_version=$(pyenv install --list | awk '
      $1 ~ /^3\.14\.[0-9]+$/ { version = $1 }
      END { print version }
    ') || return $?
  fi
  if [[ -z "$python_version" ]]; then
    logerror "Nenhuma versão estável do Python 3.14 foi encontrada pelo pyenv."
    return 1
  fi
  PYTHON_SETUP_STEP="Install Python $python_version"
  run_install_job "Install Python $python_version" \
    pyenv install --skip-existing "$python_version" || return $?
  if [[ "${LAST_INSTALL_JOB_SKIPPED:-0}" == 1 ]]; then
    loginfo "Python runtime install skipped; pulando Python-specific setup."
    return 0
  fi
  PYTHON_SETUP_STEP="Select global Python $python_version"
  pyenv global "$python_version" || return $?

  for tool in pre-commit pyright mypy ruff ty deptry pip-check-reqs scons tavily-cli; do
    PYTHON_SETUP_STEP="Install $tool with uv"
    install_uv_tool_if_missing "$tool" || return $?
  done

  PYTHON_SETUP_STEP="Resolve the pyenv interpreter"
  python_path=$(pyenv which python) || return $?
  PYTHON_SETUP_STEP="Sync the dotfiles development environment"
  loginfo "Syncing the dotfiles development environment from uv.lock..."
  # Always target this checkout, not the caller's cwd or another active venv.
  run_install_job "Sync Python project environment" \
    env UV_PROJECT_ENVIRONMENT="$REPO_DIR/.venv" uv sync \
    --project "$REPO_DIR" --locked --python "$python_path" || return $?
}
