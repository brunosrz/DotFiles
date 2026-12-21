#!/data/data/com.termux/files/usr/bin/bash

set -Eeuo pipefail

AI_HOME="${AI_HOME:-$HOME/ai}"
MODEL_DIR="$AI_HOME/models"
CONFIG_DIR="$AI_HOME/config"

# Pode ser substituído antes da execução para escolher outro GGUF.
MODEL_REPO="${MODEL_REPO:-Qwen/Qwen2.5-1.5B-Instruct-GGUF}"
MODEL_FILE="${MODEL_FILE:-qwen2.5-1.5b-instruct-q4_k_m.gguf}"
MODEL_URL="${MODEL_URL:-https://huggingface.co/$MODEL_REPO/resolve/main/$MODEL_FILE}"
INSTALL_TURBOQUANT="${INSTALL_TURBOQUANT:-0}"
INSTALL_IMAGE="${INSTALL_IMAGE:-1}"

# Modelo de imagem (instalado por padrão; --no-image pula): checkpoint anime SD 1.5
# NSFW-capable quantizado em GGUF, para uso pessoal adulto. Pode ser
# substituído antes da execução, no mesmo padrão do modelo de texto.
IMAGE_MODEL_REPO="${IMAGE_MODEL_REPO:-genai-archive/anything-v5-gguf}"
IMAGE_MODEL_FILE="${IMAGE_MODEL_FILE:-anything-v5.q8_0.gguf}"
IMAGE_MODEL_URL="${IMAGE_MODEL_URL:-https://huggingface.co/$IMAGE_MODEL_REPO/resolve/main/$IMAGE_MODEL_FILE}"
# LCM-LoRA SD 1.5 (latent-consistency, OpenRAIL++): destila a geração
# para 2-8 passos; é o que o preset `img --fast` usa. ~128 MiB.
LCM_LORA_URL="${LCM_LORA_URL:-https://huggingface.co/latent-consistency/lcm-lora-sdv1-5/resolve/main/pytorch_lora_weights.safetensors}"
LCM_LORA_FILE="${LCM_LORA_FILE:-lcm-lora-sdv1-5.safetensors}"

TERMUX_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

for arg in "$@"; do
  case "$arg" in
    --turboquant) INSTALL_TURBOQUANT=1 ;;
    --image) INSTALL_IMAGE=1 ;;
    --no-image) INSTALL_IMAGE=0 ;;
    --help)
      printf 'Uso: ./install.sh [--turboquant] [--no-image]\n'
      printf '  --no-image  pula o modelo de imagem (GGUF Q8_0, ~1,7 GiB + LCM-LoRA)\n'
      exit 0
      ;;
    *) printf 'Opção desconhecida: %s\n' "$arg" >&2; exit 2 ;;
  esac
done

info() { printf '\n==> %s\n' "$1"; }

check_termux() {
  if [[ "${PREFIX:-}" != "/data/data/com.termux/files/usr" ]] ||
    ! command -v pkg >/dev/null 2>&1 ||
    ! command -v termux-info >/dev/null 2>&1; then
    printf 'Erro: este instalador deve ser executado no Termux nativo.\n' >&2
    exit 1
  fi
  if [[ "$(uname -m)" != "aarch64" ]]; then
    printf 'Erro: este instalador foi preparado para Android ARM64.\n' >&2
    exit 1
  fi
}

check_files() {
  local file missing=0
  for file in .termux/colors.properties .termux/termux.properties \
    zsh/.zshrc zsh/aliases .tmux.conf; do
    if [ ! -f "$TERMUX_DIR/$file" ]; then
      printf 'Arquivo ausente: %s\n' "$file" >&2
      missing=1
    fi
  done
  (( missing == 0 )) || exit 1
}

check_resources() {
  local available_disk available_ram
  available_disk=$(df -Pk "$HOME" | awk 'NR==2 {print $4}')
  available_ram=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
  if (( available_disk < 5 * 1024 * 1024 )); then
    printf 'Erro: são necessários pelo menos 5 GiB livres.\n' >&2
    exit 1
  fi
  printf 'Espaço livre: %s MiB | RAM disponível: %s MiB\n' \
    "$((available_disk / 1024))" "$((available_ram / 1024))"
}

check_termux
check_files
check_resources

backup_file() {
  local target=$1
  if [ -e "$target" ] || [ -L "$target" ]; then
    local backup_dir="$HOME/.termux-backups/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$backup_dir"
    cp -a "$target" "$backup_dir/"
  fi
}

install_file() {
  local source=$1 target=$2
  backup_file "$target"
  mkdir -p "$(dirname -- "$target")"
  cp -f "$source" "$target"
}

info "Atualizando o Termux"
pkg update -y
pkg upgrade -y

info "Instalando dependências"
pkg install -y bash coreutils curl git gh jq openssh openssl openssl-tool procps tmux htop zsh python llama-cpp onnxruntime ncurses ncurses-utils termux-services
hash -r
git config --global http.version HTTP/1.1
if ! command -v openssl >/dev/null 2>&1; then
  printf 'openssl-tool foi instalado, mas o executável não está no PATH do Termux.\n' >&2
  exit 1
fi

mkdir -p "$MODEL_DIR" "$CONFIG_DIR" "$AI_HOME/logs" "$AI_HOME/run" "$AI_HOME/bin" "$AI_HOME/images" "$HOME/.termux"
chmod 700 "$CONFIG_DIR" "$AI_HOME"
if [ ! -f "$CONFIG_DIR/laya.conf" ]; then
  umask 077
  laya_api_key="laya_$(openssl rand -hex 24)"
  cat > "$CONFIG_DIR/laya.conf" <<EOF
LAYA_HOST="0.0.0.0"
LAYA_PORT="8123"
LAYA_DEVICE="cpu"
LAYA_MODELS="multilingual"
LAYA_PRELOAD="1"
LAYA_API_KEY="$laya_api_key"
EOF
  umask 022
fi
chmod 600 "$CONFIG_DIR/laya.conf"
cat > "$CONFIG_DIR/hardware.conf" <<EOF
CPU_ARCH="$(uname -m)"
CPU_CORES="$(nproc 2>/dev/null || printf 1)"
RAM_TOTAL_KIB="$(awk '/MemTotal:/ {print $2}' /proc/meminfo)"
RAM_AVAILABLE_KIB="$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)"
GPU_HARDWARE="$(getprop ro.hardware 2>/dev/null || printf unknown)"
GPU_RENDERER="$(getprop ro.hardware.egl 2>/dev/null || printf unknown)"
COLLECTED_AT="$(date -Iseconds)"
EOF
chmod 600 "$CONFIG_DIR/hardware.conf"

if ! command -v llama-server >/dev/null 2>&1; then
  printf 'llama-server não foi encontrado após instalar llama-cpp.\n' >&2
  exit 1
fi

info "Instalando configuração do Termux"
install_file "$TERMUX_DIR/.termux/colors.properties" "$HOME/.termux/colors.properties"
install_file "$TERMUX_DIR/.termux/termux.properties" "$HOME/.termux/termux.properties"
if [ -f "$TERMUX_DIR/.termux/font.ttf" ]; then
  install_file "$TERMUX_DIR/.termux/font.ttf" "$HOME/.termux/font.ttf"
fi
command -v termux-reload-settings >/dev/null 2>&1 && termux-reload-settings || true

info "Instalando Zsh e aliases"
install_file "$TERMUX_DIR/zsh/.zshrc" "$HOME/.zshrc"
install_file "$TERMUX_DIR/zsh/aliases" "$HOME/.termux/aliases"
install_file "$TERMUX_DIR/.tmux.conf" "$HOME/.tmux.conf"

info "Instalando Laya Server Termux do fork brunosrz/laya"
if command -v cargo >/dev/null 2>&1 || pkg install -y rust >/dev/null 2>&1; then
  laya_src="$AI_HOME/src/laya"
  mkdir -p "$AI_HOME/src"
  if [[ ! -d "$laya_src/.git" ]]; then
    git -c http.version=HTTP/1.1 clone --depth=1 --branch feat/android-termux-laya-server \
      https://github.com/brunosrz/laya.git "$laya_src"
  else
    git -C "$laya_src" -c http.version=HTTP/1.1 fetch --depth=1 origin feat/android-termux-laya-server
    git -C "$laya_src" checkout -q feat/android-termux-laya-server
    git -C "$laya_src" reset --hard origin/feat/android-termux-laya-server
  fi
  # Android/Termux storage can race when Cargo archives many crates in parallel.
  # A single job is slower but avoids intermittent missing-object failures.
  CARGO_BUILD_JOBS=1 cargo build --manifest-path "$laya_src/laya-rust/termux/Cargo.toml" --release -j1
  install -m 700 "$laya_src/laya-rust/target/release/laya-termux" "$AI_HOME/bin/laya-termux"
else
  printf 'Laya Server: Rust não pôde ser instalado no Termux.\n' >&2
fi

# Configuração persistente do host SSH do Termux. A senha continua habilitada
# para permitir a instalação inicial da chave; depois o cliente pode desativá-la.
mkdir -p "$PREFIX/etc/ssh" "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
if [ -f "$PREFIX/etc/ssh/sshd_config" ] && ! grep -q '^# Managed by DotFiles' "$PREFIX/etc/ssh/sshd_config"; then
  mkdir -p "$HOME/.termux-backups"
  cp -a "$PREFIX/etc/ssh/sshd_config" "$HOME/.termux-backups/sshd_config.$(date +%Y%m%d-%H%M%S)"
fi
cat > "$PREFIX/etc/ssh/sshd_config" <<'EOF'
# Managed by DotFiles
Port 8022
ListenAddress 0.0.0.0
PubkeyAuthentication yes
PasswordAuthentication yes
KbdInteractiveAuthentication yes
AuthorizedKeysFile .ssh/authorized_keys
Subsystem sftp /data/data/com.termux/files/usr/libexec/sftp-server
EOF
touch "$HOME/.ssh/authorized_keys"
chmod 600 "$HOME/.ssh/authorized_keys"
if ! command -v infocmp >/dev/null 2>&1; then
  printf 'Aviso: infocmp não foi encontrado; instale ncurses-utils se o tmux remoto reclamar de terminfo.\n' >&2
fi
if [ "${SHELL:-}" != "$PREFIX/bin/zsh" ]; then
  chsh -s "$PREFIX/bin/zsh" 2>/dev/null || true
fi

info "Baixando o modelo GGUF"
model_path="$MODEL_DIR/$MODEL_FILE"
if [ ! -s "$model_path" ]; then
  curl --fail --location --retry 5 --retry-delay 3 --continue-at - \
    --output "$model_path.part" "$MODEL_URL"
  mv "$model_path.part" "$model_path"
fi
[ "$(head -c 4 "$model_path")" = "GGUF" ] || {
  printf 'O arquivo baixado não é um GGUF válido: %s\n' "$model_path" >&2
  exit 1
}

if [ ! -f "$CONFIG_DIR/server.conf" ]; then
  umask 077
  api_key="$(openssl rand -hex 24)"
  cat > "$CONFIG_DIR/server.conf" <<EOF
MODEL="$model_path"
MODEL_ALIAS="$(basename "$model_path" .gguf)"
HOST="0.0.0.0"
PORT="8080"
CONTEXT="2048"
THREADS="4"
BATCH="128"
GPU_LAYERS="0"
API_KEY="$api_key"
EOF
  umask 022
fi
chmod 600 "$CONFIG_DIR/server.conf"
# Keep the configured alias synchronized with the selected GGUF instead of
# leaving a stale qwen-local alias on another model.
current_model=$(sed -n 's/^MODEL="\(.*\)"/\1/p' "$CONFIG_DIR/server.conf")
current_alias=$(basename "$current_model" .gguf)
if grep -q '^MODEL_ALIAS=' "$CONFIG_DIR/server.conf"; then
  sed -i "s|^MODEL_ALIAS=.*|MODEL_ALIAS=\"$current_alias\"|" "$CONFIG_DIR/server.conf"
else
  printf 'MODEL_ALIAS="%s"\n' "$current_alias" >> "$CONFIG_DIR/server.conf"
fi
chmod 600 "$CONFIG_DIR/server.conf"

cat > "$PREFIX/bin/ai" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
AI_HOME="${AI_HOME:-$HOME/ai}"
source "$AI_HOME/config/server.conf"
MODEL_ALIAS="${MODEL_ALIAS:-$(basename "$MODEL" .gguf)}"
LOG="$AI_HOME/logs/server.log"
PID="$AI_HOME/run/server.pid"

running() {
  [ -s "$PID" ] || return 1
  local pid
  pid="$(cat "$PID")"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  # Android may expose a truncated or wrapper-specific /proc comm name while
  # llama-server is loading.  The PID liveness check is authoritative here.
  kill -0 "$pid" 2>/dev/null
}

healthy() {
  curl -fsS --max-time 2 -H "Authorization: Bearer $API_KEY" \
    "http://127.0.0.1:$PORT/health" >/dev/null 2>&1
}

start() {
  if healthy; then
    echo "Servidor já está em execução em http://$HOST:$PORT"
    return 0
  fi
  if running; then
    echo "Servidor já está carregando (PID $(cat "$PID"))."
    return 0
  fi
  command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock || true
  : > "$LOG"
  nohup llama-server --model "$MODEL" --host "$HOST" \
    --alias "$MODEL_ALIAS" \
    --port "$PORT" --ctx-size "$CONTEXT" --threads "$THREADS" \
    --threads-batch "$THREADS" --batch-size "$BATCH" \
    --n-gpu-layers "$GPU_LAYERS" --parallel 1 --cache-ram 0 \
    --api-key "$API_KEY" \
    --jinja >> "$LOG" 2>&1 &
  echo $! > "$PID"
  echo "Aguardando o modelo carregar..."
  for ((i = 0; i < 120; i++)); do
    if healthy; then
      echo "Servidor pronto em http://$HOST:$PORT"
      return 0
    fi
    if ! running; then
      sleep 1
      healthy && {
        echo "Servidor pronto em http://$HOST:$PORT"
        return 0
      }
      echo "Falha ao iniciar o servidor."
      tail -n 30 "$LOG"
      rm -f "$PID"
      return 1
    fi
    sleep 1
  done
  echo "Tempo de espera excedido; consulte: ai logs"
  return 1
}

stop() {
  if running; then
    kill "$(cat "$PID")"
    for ((i = 0; i < 20; i++)); do
      running || break
      sleep 0.25
    done
  fi
  rm -f "$PID"
  pkill -TERM -f '[l]aya-serve' 2>/dev/null || true
  if [ -s "$AI_HOME/run/laya.pid" ]; then
    laya_pid="$(cat "$AI_HOME/run/laya.pid")"
    if [[ "$laya_pid" =~ ^[0-9]+$ ]]; then
      kill "$laya_pid" 2>/dev/null || true
    fi
    rm -f "$AI_HOME/run/laya.pid"
  fi
  pkill -TERM -x laya-termux 2>/dev/null || true
  if [ -s "$AI_HOME/run/turbo.pid" ]; then
    turbo_pid="$(cat "$AI_HOME/run/turbo.pid")"
    if [[ "$turbo_pid" =~ ^[0-9]+$ ]]; then
      kill "$turbo_pid" 2>/dev/null || true
    fi
    rm -f "$AI_HOME/run/turbo.pid"
  fi
  command -v termux-wake-unlock >/dev/null 2>&1 && termux-wake-unlock || true
  tmux kill-session -t ai 2>/dev/null || true
  echo "Servidores normal e TurboQuant parados."
}

turbo() {
  local binary="$AI_HOME/bin/llama-server-turbo"
  [[ -x "$binary" ]] || {
    echo "Binário TurboQuant não encontrado: $binary" >&2
    echo "Execute ai-turbo-build primeiro." >&2
    return 1
  }
  mkdir -p "$AI_HOME/logs" "$AI_HOME/run"
  turbo_libdir="$AI_HOME/src/lune-turboquant/build/bin"
  LD_LIBRARY_PATH="$turbo_libdir:${PREFIX:-/data/data/com.termux/files/usr}/lib" \
  nohup "$binary" --model "$MODEL" \
    --alias "$MODEL_ALIAS-turbo" \
    --host "$HOST" --port "$PORT" --ctx-size "$CONTEXT" \
    --threads "$THREADS" --threads-batch "$THREADS" --batch-size 32 \
    --cache-type-k turbo3 --cache-type-v turbo3 --n-gpu-layers 0 --api-key "$API_KEY" \
    --jinja >>"$AI_HOME/logs/turbo.log" 2>&1 &
  echo $! >"$AI_HOME/run/turbo.pid"
  local turbo_url="http://127.0.0.1:$PORT/health"
  for _ in {1..20}; do
    if curl -fsS "$turbo_url" >/dev/null 2>&1; then
      echo "TurboQuant pronto em http://$HOST:$PORT/v1"
      return 0
    fi
    sleep 1
  done
  echo "TurboQuant não abriu a porta $PORT. Veja: $AI_HOME/logs/turbo.log" >&2
  kill "$(cat "$AI_HOME/run/turbo.pid")" 2>/dev/null || true
  return 1
}

case "${1:-status}" in
  start) start ;;
  stop) stop ;;
  restart) stop; start ;;
  status) if running; then echo "ativo (PID $(cat "$PID")) — http://$HOST:$PORT"; else echo "parado — http://$HOST:$PORT"; fi ;;
  logs) touch "$LOG"; tail -f "$LOG" ;;
  config) sed -E 's/^API_KEY=.*/API_KEY="(oculta)"/' "$AI_HOME/config/server.conf" ;;
  turbo) turbo ;;
  *) printf 'Uso: ai {start|stop|restart|status|logs|config|turbo}\n'; exit 2 ;;
esac
EOF
chmod 700 "$PREFIX/bin/ai"

cat > "$PREFIX/bin/ai-turbo-build" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
root="${AI_HOME:-$HOME/ai}"
src="$root/src/lune-turboquant"
mkdir -p "$root/src" "$root/bin"
pkg install -y git clang cmake make
if [[ ! -d "$src/.git" ]]; then
  git -c http.version=HTTP/1.1 clone --depth=1 --filter=blob:none \
    https://github.com/CoderDayton/lune-turboquant.git "$src" || {
    rm -rf "$src"
    git -c http.version=HTTP/1.1 clone --depth=1 \
      https://github.com/CoderDayton/lune-turboquant.git "$src"
  }
else
  git -C "$src" -c http.version=HTTP/1.1 fetch --depth=1 --prune origin main
  git -C "$src" pull --ff-only
fi
cmake -S "$src" -B "$src/build" -DGGML_NATIVE=OFF -DGGML_CPU=ON -DGGML_OPENMP=OFF
cmake --build "$src/build" --target llama-server -j2
cp "$src/build/bin/llama-server" "$root/bin/llama-server-turbo"
chmod 700 "$root/bin/llama-server-turbo"
echo "Binário TurboQuant instalado em $root/bin/llama-server-turbo"
EOF
chmod 700 "$PREFIX/bin/ai-turbo-build"

cat > "$PREFIX/bin/img" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
AI_HOME="${AI_HOME:-$HOME/ai}"
CONFIG="$AI_HOME/config/image.conf"
BIN="$AI_HOME/bin/sd-cli"

# Padrões de QUALIDADE para SD 1.5 anime; image.conf sobrescreve.
# Q8_0 + dpm++2m/karras: o dpm++2m converge em menos passos que o
# euler_a sem perder detalhe, então 12 passos miram a qualidade dos
# 20 passos euler_a medidos em ~47 min, em bem menos tempo.
IMAGE_MODEL="$AI_HOME/models/anything-v5.q8_0.gguf"
IMAGE_WIDTH="512"
IMAGE_HEIGHT="512"
IMAGE_STEPS="12"
IMAGE_CFG="7"
IMAGE_THREADS="4"
IMAGE_SAMPLER="dpm++2m"
IMAGE_SCHEDULER="karras"
IMAGE_VAE_TILE="512"
IMAGE_LORA_DIR="$AI_HOME/models/loras"
IMAGE_NEGATIVE="lowres, bad anatomy, bad hands, extra fingers, missing fingers, worst quality, low quality, blurry, watermark, text"
# shellcheck disable=SC1090
[ -r "$CONFIG" ] && source "$CONFIG"

usage() {
  cat <<'HELP'
Uso:
  img "prompt" [opções]     gera com qualidade (padrão) em ~/ai/images/ e copia para a galeria
  img status                mostra binário, modelo e configuração
  img config                mostra image.conf
  img build                 compila o stable-diffusion.cpp (img-build)
  img help                  esta ajuda

Opções de geração:
  --negative TEXTO   prompt negativo (padrão: qualidade/anatomia)
  --size LxA         tamanho, ex.: 512x512 (padrão) ou 512x768 (retrato, ~1,5x o tempo)
  --steps N          passos de amostragem (padrão: 12; 15-20 = mais detalhe, mais tempo)
  --cfg N            CFG scale (padrão: 7)
  --seed N           seed; -1 ou omitido gera uma aleatória
  --sampler NOME     dpm++2m (padrão), euler_a, euler, lcm, ...
  --scheduler NOME   karras (padrão), discrete, lcm, ...
  --vae-tile N       tile do VAE em px (padrão: 512; 256 usa menos RAM)
  --fast             rascunho rápido: LCM-LoRA, 6 passos, CFG 1 (perda visível de qualidade)
  --threads N        threads de CPU (padrão: 4)
  --model PATH       outro checkpoint GGUF/safetensors
  --keep-ai          não parar o llama-server antes de gerar

Sem filtro: o que gera é o checkpoint carregado. Uso pessoal adulto.
HELP
}

stop_text_server() {
  local stopped=0 pid_file pid
  for pid_file in "$AI_HOME/run/server.pid" "$AI_HOME/run/turbo.pid"; do
    [ -s "$pid_file" ] || continue
    pid="$(cat "$pid_file")"
    if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
      echo "Parando o servidor de texto (PID $pid) para liberar RAM..."
      kill "$pid" 2>/dev/null || true
      stopped=1
    fi
    rm -f "$pid_file"
  done
  if (( stopped )); then
    sleep 2
    echo "Servidor de texto parado. Reinicie depois com: ai start"
  fi
}

status() {
  if [ -x "$BIN" ]; then echo "sd-cli: $BIN"; else echo "sd-cli: ausente (execute: img-build)"; fi
  if [ -s "$IMAGE_MODEL" ]; then echo "modelo: $IMAGE_MODEL"; else echo "modelo: ausente em $IMAGE_MODEL (execute: ./install.sh)"; fi
  echo "padrões: ${IMAGE_WIDTH}x${IMAGE_HEIGHT}, $IMAGE_STEPS passos, CFG $IMAGE_CFG, sampler $IMAGE_SAMPLER, $IMAGE_THREADS threads, tile VAE ${IMAGE_VAE_TILE}px"
  if [ -s "$IMAGE_LORA_DIR/lcm-lora-sdv1-5.safetensors" ]; then echo "LCM-LoRA: pronto (img --fast, rascunho)"; else echo "LCM-LoRA: ausente (execute: ./install.sh)"; fi
  echo "saída: $AI_HOME/images/"
}

generate() {
  local prompt="" negative="$IMAGE_NEGATIVE" width="$IMAGE_WIDTH" height="$IMAGE_HEIGHT"
  local steps="$IMAGE_STEPS" cfg="$IMAGE_CFG" seed="-1" sampler="$IMAGE_SAMPLER"
  local threads="$IMAGE_THREADS" model="$IMAGE_MODEL" keep_ai=0
  local scheduler="$IMAGE_SCHEDULER" vae_tile="$IMAGE_VAE_TILE" fast=0
  while (($#)); do
    case "$1" in
      --negative) negative=$2; shift 2 ;;
      --size) width=${2%x*}; height=${2#*x}; shift 2 ;;
      --steps) steps=$2; shift 2 ;;
      --cfg) cfg=$2; shift 2 ;;
      --seed) seed=$2; shift 2 ;;
      --sampler) sampler=$2; shift 2 ;;
      --threads) threads=$2; shift 2 ;;
      --model) model=$2; shift 2 ;;
      --keep-ai) keep_ai=1; shift ;;
      --scheduler) scheduler=$2; shift 2 ;;
      --vae-tile) vae_tile=$2; shift 2 ;;
      --fast)
        # Rascunho: LCM-LoRA em 6 passos/CFG 1 é rápido, mas perde
        # qualidade de forma visível (medido em 2026-12-20). O padrão
        # sem --fast é o caminho de qualidade. Opções depois do
        # --fast sobrescrevem o preset.
        fast=1; width=512; height=512; steps=6; cfg=1
        sampler="lcm"; scheduler="lcm"; shift ;;
      --) shift; prompt="${prompt:+$prompt }$*"; break ;;
      -*) echo "Opção desconhecida: $1" >&2; usage >&2; exit 2 ;;
      *) prompt="${prompt:+$prompt }$1"; shift ;;
    esac
  done
  [ -n "$prompt" ] || { usage >&2; exit 2; }
  local -a extra_args=()
  if (( fast )); then
    [ -s "$IMAGE_LORA_DIR/lcm-lora-sdv1-5.safetensors" ] || {
      echo "LCM-LoRA não encontrado em $IMAGE_LORA_DIR; rode ./install.sh" >&2; exit 1; }
    prompt="$prompt <lora:lcm-lora-sdv1-5.safetensors:1>"
    extra_args+=(--lora-model-dir "$IMAGE_LORA_DIR")
  fi
  [ -n "$scheduler" ] && extra_args+=(--scheduler "$scheduler")
  [[ "$width" =~ ^[0-9]+$ && "$height" =~ ^[0-9]+$ ]] || {
    echo "Tamanho inválido; use --size LxA, ex.: 512x768" >&2; exit 2; }
  [ -x "$BIN" ] || { echo "sd-cli não encontrado. Compile com: img-build" >&2; exit 1; }
  [ -s "$model" ] || {
    echo "Modelo não encontrado: $model" >&2
    echo "Baixe com: ./install.sh" >&2
    exit 1
  }
  if [ "$seed" = "-1" ]; then
    seed=$((RANDOM * 32768 + RANDOM))
  fi
  mkdir -p "$AI_HOME/images" "$AI_HOME/logs"
  (( keep_ai )) || stop_text_server
  command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock || true
  local out
  out="$AI_HOME/images/$(date +%Y%m%d-%H%M%S)-seed${seed}.png"
  echo "Gerando ${width}x${height}, $steps passos, seed $seed (qualidade leva minutos na CPU)..."
  "$BIN" -m "$model" -p "$prompt" -n "$negative" \
    -W "$width" -H "$height" --steps "$steps" --cfg-scale "$cfg" \
    -s "$seed" -t "$threads" --sampling-method "$sampler" \
    --vae-tiling --vae-tile-size "${vae_tile}x${vae_tile}" \
    "${extra_args[@]}" -o "$out" 2>&1 | tee "$AI_HOME/logs/image.log"
  command -v termux-wake-unlock >/dev/null 2>&1 && termux-wake-unlock || true
  [ -s "$out" ] || { echo "A geração não produziu arquivo; veja $AI_HOME/logs/image.log" >&2; exit 1; }
  echo "Imagem salva em: $out"
  # ~/ai é privado do Termux e não aparece na galeria. Copia para a
  # pasta pública de imagens (~/storage/pictures, criada pelo
  # termux-setup-storage) e pede a varredura de mídia do Android.
  if [ -d "$HOME/storage/pictures" ]; then
    gallery="$HOME/storage/pictures/TermuxAI"
    mkdir -p "$gallery"
    cp "$out" "$gallery/"
    command -v termux-media-scan >/dev/null 2>&1 && termux-media-scan "$gallery/$(basename "$out")" >/dev/null 2>&1 || true
    echo "Cópia na galeria: $gallery/$(basename "$out")"
  else
    echo "Para aparecer na galeria, rode termux-setup-storage uma vez e gere de novo," >&2
    echo "ou copie manualmente: cp \"$out\" ~/storage/pictures/" >&2
  fi
}

case "${1:-help}" in
  status) status ;;
  config) [ -r "$CONFIG" ] && cat "$CONFIG" || echo "image.conf ainda não existe; execute: ./install.sh" ;;
  build) exec img-build "${@:2}" ;;
  help|--help|-h) usage ;;
  *) generate "$@" ;;
esac
EOF
chmod 700 "$PREFIX/bin/img"

cat > "$PREFIX/bin/img-build" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
root="${AI_HOME:-$HOME/ai}"
src="$root/src/stable-diffusion.cpp"
mkdir -p "$root/src" "$root/bin"
pkg install -y git clang cmake make
if [[ ! -d "$src/.git" ]]; then
  git -c http.version=HTTP/1.1 clone --recursive --depth=1 --shallow-submodules \
    https://github.com/leejet/stable-diffusion.cpp.git "$src"
else
  git -C "$src" -c http.version=HTTP/1.1 pull --ff-only
  git -C "$src" submodule update --init --recursive --depth=1
fi
# CPU/NEON é o caminho garantido no Exynos. Vulkan é experimental
# (IMG_VULKAN=1): a Mali pode ou não cooperar com o driver; se o build
# ou a geração falhar, rode de novo sem a variável para voltar à CPU.
cmake_args=(-DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DSD_WEBP=OFF -DSD_WEBM=OFF -DSD_OPENSSL=OFF)
if [[ "${IMG_VULKAN:-0}" == 1 ]]; then
  echo "Build experimental com Vulkan (IMG_VULKAN=1)."
  cmake_args+=(-DSD_VULKAN=ON)
fi
cmake -S "$src" -B "$src/build" "${cmake_args[@]}"
cmake --build "$src/build" --target sd-cli -j2
cp "$src/build/bin/sd-cli" "$root/bin/sd-cli"
chmod 700 "$root/bin/sd-cli"
if [ -x "$src/build/bin/sd-server" ]; then
  cp "$src/build/bin/sd-server" "$root/bin/sd-server"
  chmod 700 "$root/bin/sd-server"
fi
echo "sd-cli instalado em $root/bin/sd-cli"
echo "Teste com: img status"
EOF
chmod 700 "$PREFIX/bin/img-build"

cat > "$PREFIX/bin/ai-laya-install" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
exec "$HOME/DotFiles/termux/install.sh"
EOF
chmod 700 "$PREFIX/bin/ai-laya-install"

cat > "$PREFIX/bin/ai-help" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
cat <<'HELP'
ai-start       iniciar servidor
ai-stop        parar servidor
ai-status      mostrar estado
ai-logs        acompanhar log
ai-restart     reiniciar servidor
ai-turbo       iniciar TurboQuant experimental na porta 8081
ai-turbo-build compilar fork TurboQuant para Android ARM64
ai-laya       iniciar Laya Server experimental na porta 8123
ai-laya-install instalar/reparar Laya Server (CPU/ONNX)
ai-config     presets min/normal/extra, RAM, contexto, CPU, porta e modelo
ai-tmux        TurboQuant + Laya (use --no-turbo para llama.cpp, --no-laya para omitir Laya, --only-laya somente Laya)
ai-monitor     monitorar CPU/RAM/temperatura
tm             sessão tmux principal
tm-new         criar sessão tmux
tm-list        listar sessões tmux
ip-local       mostrar IPs locais
ip-tailnet     mostrar IP Tailscale
ssh-start      iniciar SSH do Termux na porta 8022 para acesso pelo PC
ssh-status     verificar estado do SSH do Termux
dotfiles-update atualizar DotFiles com HTTP/1.1 e fetch raso
HELP
EOF
chmod 700 "$PREFIX/bin/ai-help"

cat > "$PREFIX/bin/shizuku-install" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
apk="$HOME/storage/downloads/Shizuku.apk"
mkdir -p "$(dirname "$apk")"
url="$(curl -fsSL https://api.github.com/repos/RikkaApps/Shizuku/releases/latest | jq -r '.assets[] | select(.name|endswith(".apk")) | .browser_download_url' | head -n1)"
[[ -n "$url" && "$url" != null ]] || { echo 'Não foi possível localizar o APK oficial do Shizuku.' >&2; exit 1; }
curl -fL "$url" -o "$apk"
echo "APK salvo em: $apk"
termux-open "$apk" >/dev/null 2>&1 || true
echo 'Depois abra Shizuku, ative Depuração sem fio e toque em Iniciar.'
EOF
chmod 700 "$PREFIX/bin/shizuku-install"

cat > "$PREFIX/bin/apps-stop" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
if ! command -v rish >/dev/null 2>&1; then
  echo 'Shizuku/rish não está disponível. Execute shizuku-install e configure o rish pelo menu Use adb shell do Shizuku.' >&2
  exit 1
fi
state="$HOME/.apps-stop.packages"
rish -c 'pm list packages -3 | cut -d: -f2' > "$state"
rish -c '
mem_available() { awk "/^MemAvailable:/ {print \$2}" /proc/meminfo; }
cpu_load() { awk "{print \$1}" /proc/loadavg; }
mem_before=$(mem_available); cpu_before=$(cpu_load)
echo "=== antes ==="
echo "RAM disponível: ${mem_before} kB"
echo "Carga CPU (1 min): ${cpu_before}"
for p in $(pm list packages -3 | cut -d: -f2); do
  case "$p" in
    com.termux|com.termux.api|com.tailscale.ipn|com.whatsapp|com.google.android.inputmethod.latin|moe.shizuku.privileged.api|com.wo.voice2|com.microsoft.launcher) ;;
    *)
      cmd appops set "$p" RUN_ANY_IN_BACKGROUND ignore 2>/dev/null || true
      cmd appops set "$p" RUN_IN_BACKGROUND ignore 2>/dev/null || true
      if pids=$(pidof "$p" 2>/dev/null); then
        echo "encerrando processo ativo: $p (PID $pids)"
        am force-stop "$p"
      fi
      ;;
  esac
done
sleep 2
mem_after=$(mem_available); cpu_after=$(cpu_load)
echo "=== depois ==="
echo "RAM disponível: ${mem_after} kB"
echo "Carga CPU (1 min): ${cpu_after}"
awk -v b="$mem_before" -v a="$mem_after" "BEGIN {printf \"RAM liberada: %.1f MiB\\n\", (a-b)/1024}"
awk -v b="$cpu_before" -v a="$cpu_after" "BEGIN {printf \"Redução da carga CPU: %.2f\\n\", b-a}"
'
EOF
chmod 700 "$PREFIX/bin/apps-stop"

cat > "$PREFIX/bin/apps-start" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
command -v rish >/dev/null 2>&1 || { echo 'Shizuku/rish não está disponível.' >&2; exit 1; }
state="$HOME/.apps-stop.packages"
[[ -s "$state" ]] || { echo 'Nenhuma lista do apps-stop encontrada.'; exit 0; }
while IFS= read -r p; do
  [[ -n "$p" ]] || continue
  rish -c "cmd appops set '$p' RUN_ANY_IN_BACKGROUND allow 2>/dev/null; cmd appops set '$p' RUN_IN_BACKGROUND allow 2>/dev/null"
done < "$state"
rm -f "$state"
echo 'Restrições removidas. Abra os aplicativos manualmente quando quiser usá-los.'
EOF
chmod 700 "$PREFIX/bin/apps-start"

cat > "$PREFIX/bin/ai-monitor" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
while true; do
  clear
  printf '=== llama-server ===\n'
  ps -A -o PID,RSS,CPU,ARGS 2>/dev/null | grep '[l]lama-server' || true
  printf '\n=== memória ===\n'
  free -h 2>/dev/null || head -5 /proc/meminfo
  printf '\n=== temperatura ===\n'
  for sensor in /sys/class/thermal/thermal_zone*/temp; do
    [ -r "$sensor" ] || continue
    awk '{printf "%.1f°C\n", $1/1000}' "$sensor"
  done
  sleep 2
done
EOF
chmod 700 "$PREFIX/bin/ai-monitor"

cat > "$PREFIX/bin/dotfiles-update" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
repo="${DOTFILES_DIR:-$HOME/DotFiles}"
if [[ ! -d "$repo/.git" ]]; then
  command -v gh >/dev/null 2>&1 || { echo 'Instale o GitHub CLI: pkg install gh' >&2; exit 1; }
  gh repo clone brunosrz/DotFiles "$repo" -- --depth=1
  exit 0
fi
cd "$repo"
git -c http.version=HTTP/1.1 fetch --depth=1 --prune origin master
git pull --ff-only
EOF
chmod 700 "$PREFIX/bin/dotfiles-update"

cat > "$PREFIX/bin/ai-config" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
config="${AI_HOME:-$HOME/ai}/config/server.conf"
[[ -f "$config" ]] || { echo "Configuração não encontrada: $config" >&2; exit 1; }
usage() {
  printf '%s\n' 'Uso: ai-config [opções]' '  --preset min|normal|extra aplicar preset' '  --ram 2g|4g|6g       aplicar perfil de memória' '  --context N           definir contexto' '  --threads N           definir threads' '  --batch N             definir lote' '  --host HOST           definir endereço de escuta' '  --port N              definir porta' '  --model PATH          definir modelo GGUF' '  --gpu-layers N        definir camadas GPU' '  --hardware            mostrar hardware detectado' '  --show                mostrar configuração sem a API key'
}
set_value() {
  local key=$1 value=$2
  if grep -q "^${key}=" "$config"; then
    sed -i "s|^${key}=.*|${key}=\"${value//\/\\/}\"|" "$config"
  else
    printf '%s="%s"\n' "$key" "$value" >> "$config"
  fi
}
while (($#)); do
  case "$1" in
    --preset) case "${2:-}" in min) set_value CONTEXT 2048; set_value BATCH 16; set_value THREADS 2 ;; normal) set_value CONTEXT 8192; set_value BATCH 32; set_value THREADS 4 ;; extra) set_value CONTEXT 16384; set_value BATCH 64; set_value THREADS 6 ;; *) echo 'Use preset min, normal ou extra.' >&2; exit 2 ;; esac; shift 2 ;;
    --ram) case "${2:-}" in 2g) set_value CONTEXT 2048; set_value BATCH 16; set_value THREADS 2 ;; 4g) set_value CONTEXT 8192; set_value BATCH 32; set_value THREADS 4 ;; 6g) set_value CONTEXT 16384; set_value BATCH 64; set_value THREADS 6 ;; *) echo 'Use perfil 2g, 4g ou 6g.' >&2; exit 2 ;; esac; shift 2 ;;
    --context|--ctx-size) set_value CONTEXT "$2"; shift 2 ;;
    --threads) set_value THREADS "$2"; shift 2 ;;
    --batch|--batch-size) set_value BATCH "$2"; shift 2 ;;
    --host) set_value HOST "$2"; shift 2 ;;
    --port) set_value PORT "$2"; shift 2 ;;
    --model) set_value MODEL "$2"; shift 2 ;;
    --gpu-layers) set_value GPU_LAYERS "$2"; shift 2 ;;
    --hardware) cat "${config%/*}/hardware.conf"; shift ;;
    --show) sed -E 's/^API_KEY=.*/API_KEY="(oculta)"/' "$config"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Opção desconhecida: $1" >&2; usage >&2; exit 2 ;;
  esac
done
chmod 600 "$config"
echo 'Configuração atualizada. Use ai restart para aplicar.'
EOF
chmod 700 "$PREFIX/bin/ai-config"

cat > "$PREFIX/bin/termux-ssh-start" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
pkill sshd 2>/dev/null || true
exec sshd -o ListenAddress=0.0.0.0 -o PasswordAuthentication=yes -p "${TERMINAL_SSH_PORT:-8022}"
EOF
chmod 700 "$PREFIX/bin/termux-ssh-start"

cat > "$PREFIX/bin/termux-ssh-status" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
if pgrep -x sshd >/dev/null 2>&1; then
  echo "sshd ativo (porta padrão do Termux: 8022)"
else
  echo 'sshd parado; execute: termux-ssh-start'
fi
EOF
chmod 700 "$PREFIX/bin/termux-ssh-status"

# O serviço do termux-services religa o sshd após reinícios do Android/Termux.
# O .zshrc também inicia o daemon ao reabrir o app, caso o Android o tenha
# encerrado. A senha não é recriada nem armazenada em cache pelo instalador.
if command -v sv-enable >/dev/null 2>&1; then
  sv-enable sshd >/dev/null 2>&1 || true
fi


if [[ "$INSTALL_IMAGE" == 1 ]]; then
  info "Baixando o modelo de imagem GGUF"
  image_model_path="$MODEL_DIR/$IMAGE_MODEL_FILE"
  if [ ! -s "$image_model_path" ]; then
    curl --fail --location --retry 5 --retry-delay 3 --continue-at - \
      --output "$image_model_path.part" "$IMAGE_MODEL_URL"
    mv "$image_model_path.part" "$image_model_path"
  fi
  [ "$(head -c 4 "$image_model_path")" = "GGUF" ] || {
    printf 'O arquivo baixado não é um GGUF válido: %s\n' "$image_model_path" >&2
    exit 1
  }
  mkdir -p "$MODEL_DIR/loras"
  lcm_path="$MODEL_DIR/loras/$LCM_LORA_FILE"
  if [ ! -s "$lcm_path" ]; then
    info "Baixando o LCM-LoRA SD 1.5 (preset img --fast)"
    curl --fail --location --retry 5 --retry-delay 3 --continue-at - \
      --output "$lcm_path.part" "$LCM_LORA_URL"
    mv "$lcm_path.part" "$lcm_path"
  fi
  # Migração: qualidade manda. image.conf que ainda aponta para o
  # padrão anterior Q5_0 volta ao Q8_0 e aos padrões de qualidade
  # (512x512, 12 passos dpm++2m/karras). Q5_0 e LCM-LoRA não são
  # apagados. Configuração personalizada com outro modelo não é tocada.
  if [ -f "$CONFIG_DIR/image.conf" ] && [ "$IMAGE_MODEL_FILE" = "anything-v5.q8_0.gguf" ] &&
    grep -q 'anything-v5.q5_0.gguf' "$CONFIG_DIR/image.conf"; then
    sed -i "s|^IMAGE_MODEL=.*anything-v5.q5_0.gguf\"|IMAGE_MODEL=\"$image_model_path\"|" "$CONFIG_DIR/image.conf"
    sed -i 's|^IMAGE_HEIGHT="768"$|IMAGE_HEIGHT="512"|; s|^IMAGE_STEPS="20"$|IMAGE_STEPS="12"|; s|^IMAGE_SAMPLER="euler_a"$|IMAGE_SAMPLER="dpm++2m"|' "$CONFIG_DIR/image.conf"
    grep -q '^IMAGE_SCHEDULER=' "$CONFIG_DIR/image.conf" ||
      sed -i 's|^IMAGE_SAMPLER=.*|&\nIMAGE_SCHEDULER="karras"|' "$CONFIG_DIR/image.conf"
  fi
  if [ ! -f "$CONFIG_DIR/image.conf" ]; then
    cat > "$CONFIG_DIR/image.conf" <<EOF
IMAGE_MODEL="$image_model_path"
IMAGE_WIDTH="512"
IMAGE_HEIGHT="512"
IMAGE_STEPS="12"
IMAGE_CFG="7"
IMAGE_THREADS="4"
IMAGE_SAMPLER="dpm++2m"
IMAGE_SCHEDULER="karras"
IMAGE_VAE_TILE="512"
IMAGE_NEGATIVE="lowres, bad anatomy, bad hands, extra fingers, missing fingers, worst quality, low quality, blurry, watermark, text"
EOF
  fi
  chmod 600 "$CONFIG_DIR/image.conf"
  mkdir -p "$AI_HOME/images"
  printf 'Modelo de imagem pronto. Compile o motor com: img-build\n'
  printf 'Depois gere com: img "prompt em inglês" (qualidade, padrão); img --fast é só rascunho\n'
fi

if [[ "$INSTALL_TURBOQUANT" == 1 ]]; then
  info "Compilando TurboQuant para Android ARM64"
  "$PREFIX/bin/ai-turbo-build"
fi

# Baixa o catálogo de modelos pequenos somente quando ainda não estiver
# presente. Falhas individuais não impedem o restante da instalação.
if command -v zsh >/dev/null 2>&1 && [ -r "$HOME/.termux/aliases" ]; then
  zsh -lic 'ai-models-install' ||
    printf 'Alguns modelos opcionais não foram baixados; os modelos disponíveis continuam instalados. Execute ai-models-install depois.\n' >&2
fi

printf '\nInstalação concluída. Execute: ai start\n'
printf 'API local: http://127.0.0.1:8080/v1\n'
