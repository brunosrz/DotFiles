#!/data/data/com.termux/files/usr/bin/bash

set -Eeuo pipefail

AI_HOME="${AI_HOME:-$HOME/ai}"
MODEL_DIR="$AI_HOME/models"
CONFIG_DIR="$AI_HOME/config"

# Pode ser substituído antes da execução para escolher outro GGUF.
MODEL_REPO="${MODEL_REPO:-Qwen/Qwen2.5-1.5B-Instruct-GGUF}"
MODEL_FILE="${MODEL_FILE:-qwen2.5-1.5b-instruct-q4_k_m.gguf}"
MODEL_URL="${MODEL_URL:-https://huggingface.co/$MODEL_REPO/resolve/main/$MODEL_FILE}"

TERMUX_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

info() { printf '\n==> %s\n' "$1"; }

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
pkg install -y bash coreutils curl git jq openssh openssl procps tmux htop zsh llama-cpp

mkdir -p "$MODEL_DIR" "$CONFIG_DIR" "$AI_HOME/logs" "$AI_HOME/run" "$HOME/.termux"
chmod 700 "$CONFIG_DIR" "$AI_HOME"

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
MODEL_ALIAS="qwen-local"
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

cat > "$PREFIX/bin/ai" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
AI_HOME="${AI_HOME:-$HOME/ai}"
source "$AI_HOME/config/server.conf"
LOG="$AI_HOME/logs/server.log"
PID="$AI_HOME/run/server.pid"

running() { [ -s "$PID" ] && kill -0 "$(cat "$PID")" 2>/dev/null; }

start() {
  if running; then echo "Servidor já está em execução (PID $(cat "$PID"))."; return; fi
  command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock || true
  nohup llama-server --model "$MODEL" --alias "$MODEL_ALIAS" --host "$HOST" \
    --port "$PORT" --ctx-size "$CONTEXT" --threads "$THREADS" \
    --threads-batch "$THREADS" --batch-size "$BATCH" \
    --n-gpu-layers "$GPU_LAYERS" --parallel 1 --api-key "$API_KEY" \
    --jinja >> "$LOG" 2>&1 &
  echo $! > "$PID"
  echo "Servidor iniciado em http://$HOST:$PORT"
}

stop() {
  if running; then kill "$(cat "$PID")"; fi
  rm -f "$PID"
  command -v termux-wake-unlock >/dev/null 2>&1 && termux-wake-unlock || true
  echo "Servidor parado."
}

case "${1:-status}" in
  start) start ;;
  stop) stop ;;
  restart) stop; start ;;
  status) if running; then echo "ativo (PID $(cat "$PID")) — http://$HOST:$PORT"; else echo "parado — http://$HOST:$PORT"; fi ;;
  logs) tail -f "$LOG" ;;
  config) sed -E 's/^API_KEY=.*/API_KEY="(oculta)"/' "$AI_HOME/config/server.conf" ;;
  *) printf 'Uso: ai {start|stop|restart|status|logs|config}\n'; exit 2 ;;
esac
EOF
chmod 700 "$PREFIX/bin/ai"

printf '\nInstalação concluída. Execute: ai start\n'
printf 'API local: http://127.0.0.1:8080/v1\n'
