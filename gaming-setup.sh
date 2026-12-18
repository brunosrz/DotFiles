#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "$(uname -s)" != "Linux" ]] || ! command -v pacman >/dev/null 2>&1; then
  printf 'Este script requer Arch Linux (pacman).\n' >&2
  exit 1
fi

if [[ ${EUID} -eq 0 ]]; then SUDO=(); else SUDO=(sudo); fi
info() { printf '\n==> %s\n' "$1"; }

# Base gráfica, áudio, compatibilidade 32-bit e ferramentas de diagnóstico.
packages=(
  mesa lib32-mesa
  vulkan-icd-loader lib32-vulkan-icd-loader vulkan-tools
  gamemode lib32-gamemode
  mangohud lib32-mangohud
  gamescope
  lib32-libpulse openal
  lib32-libglvnd
  wine-staging wine-gecko wine-mono winetricks
  lutris umu-launcher vkd3d lib32-vkd3d
)

gpu_info=$(lspci 2>/dev/null || true)
if grep -qi 'NVIDIA' <<<"$gpu_info"; then
  packages+=(nvidia-utils lib32-nvidia-utils)
elif grep -Eqi 'AMD|ATI' <<<"$gpu_info"; then
  packages+=(vulkan-radeon lib32-vulkan-radeon)
elif grep -Eqi 'Intel|Iris|UHD|Arc' <<<"$gpu_info"; then
  packages+=(vulkan-intel lib32-vulkan-intel)
fi

info 'Instalando runtimes e ferramentas (não instala jogos, Steam ou launchers)'
"${SUDO[@]}" pacman -S --needed "${packages[@]}"

if getent group gamemode >/dev/null 2>&1 && ! id -nG "$USER" | tr ' ' '\n' | grep -qx gamemode; then
  info 'Adicionando o usuário ao grupo gamemode'
  "${SUDO[@]}" usermod -aG gamemode "$USER"
  printf 'Grupo gamemode adicionado; encerre a sessão gráfica e entre novamente para ativar as permissões.\n'
fi

mkdir -p "$HOME/.config/MangoHud" "$HOME/.config/environment.d" "$HOME/.local/bin"
mkdir -p "$HOME/Games" "$HOME/.local/share/lutris" "$HOME/.local/share/umu"
mkdir -p "$HOME/.config/systemd/user/gamemoded.service.d"

cat > "$HOME/.config/systemd/user/gamemoded.service.d/10-gaming-performance.conf" <<'EOF'
[Service]
LimitNICE=10
AmbientCapabilities=CAP_SYS_NICE
CapabilityBoundingSet=CAP_SYS_NICE
EOF

info 'Preparando diretórios para Wine, Lutris e UMU'
export WINEPREFIX="${WINEPREFIX:-$HOME/Games/default-prefix}"
mkdir -p "$WINEPREFIX"

info 'Configurando GameMode'
cat > "$HOME/.config/gamemode.ini" <<EOF
[general]
renice=10
desiredgov=performance
softrealtime=auto
inhibit_screensaver=1
EOF

info 'Configurando MangoHud'
cat > "$HOME/.config/MangoHud/MangoHud.conf" <<'EOF'
cpu_stats
gpu_stats
cpu_temp
gpu_temp
ram
vram
fps
frametime
frame_timing=1
position=top-left
font_size=20
background_alpha=0.35
round_corners=6
EOF

# Mantém o ambiente silencioso; o overlay é ativado apenas pelo game-run.
cat > "$HOME/.config/environment.d/gaming.conf" <<'EOF'
DXVK_LOG_LEVEL=none
VK_LOADER_DEBUG=none
EOF

info 'Criando wrapper para iniciar jogos com o perfil de desempenho'
cat > "$HOME/.local/bin/game-run" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
if (($# == 0)); then
  printf 'Uso: game-run COMANDO [ARGUMENTOS...]\n' >&2
  exit 2
fi
exec gamemoderun mangohud -- "$@"
EOF
chmod 0755 "$HOME/.local/bin/game-run"

cat > "$HOME/.local/bin/wine-game" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
if (($# == 0)); then
  printf 'Uso: wine-game PROGRAMA.exe [ARGUMENTOS...]\n' >&2
  exit 2
fi
export WINEPREFIX="${WINEPREFIX:-$HOME/Games/default-prefix}"
exec gamemoderun mangohud wine "$@"
EOF
chmod 0755 "$HOME/.local/bin/wine-game"

if command -v systemctl >/dev/null 2>&1; then
  systemctl --user daemon-reload
  systemctl --user enable --now gamemoded.service 2>/dev/null || true
  systemctl --user restart gamemoded.service 2>/dev/null || true
fi

info 'Validando Vulkan e GameMode'
if command -v vulkaninfo >/dev/null 2>&1; then
  vulkaninfo --summary 2>/dev/null | sed -n '1,24p' || true
else
  printf 'vulkaninfo não está disponível; verifique a instalação dos pacotes.\n' >&2
fi
if command -v gamemoded >/dev/null 2>&1; then
  gamemoded -t || true
fi

printf '\nConfiguração concluída. Nenhum jogo, Steam ou launcher de loja foi instalado.\n'
printf 'Comandos auxiliares: game-run COMANDO e wine-game PROGRAMA.exe\n'
printf 'Lutris usa Wine-GE quando selecionado; UMU permite Proton fora da Steam.\n'
printf 'Se o teste reclamar de governor/renice, encerre a sessão e entre novamente para aplicar 10-gamemode.conf.\n'
printf 'Em GPUs Intel, o GameMode não aplica otimizações específicas de vendor; Vulkan continua ativo normalmente.\n'
