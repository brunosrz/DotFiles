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
  lib32-libpulse lib32-openal
  lib32-libglvnd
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

mkdir -p "$HOME/.config/MangoHud" "$HOME/.config/environment.d" "$HOME/.local/bin"

info 'Configurando GameMode'
cat > "$HOME/.config/gamemode.ini" <<'EOF'
[general]
renice=10
desiredgov=performance
softrealtime=auto
inhibit_screensaver=1

[gpu]
apply_gpu_optimisations=accept-responsibility
gpu_device=0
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

if command -v systemctl >/dev/null 2>&1 && systemctl --user --quiet is-enabled gamemoded.service 2>/dev/null; then
  systemctl --user enable --now gamemoded.service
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

printf '\nConfiguração concluída. Nenhum jogo, Steam ou launcher foi instalado.\n'
printf 'Comando auxiliar: game-run COMANDO [ARGUMENTOS...]\n'
