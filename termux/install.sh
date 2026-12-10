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

TERMUX_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

for arg in "$@"; do
  case "$arg" in
    --turboquant) INSTALL_TURBOQUANT=1 ;;
    --help)
      printf 'Uso: ./install.sh [--turboquant]\n'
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

mkdir -p "$MODEL_DIR" "$CONFIG_DIR" "$AI_HOME/logs" "$AI_HOME/run" "$HOME/.termux"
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
ai-tmux        TurboQuant + Laya (use --no-turbo para llama.cpp, --no-laya para omitir Laya)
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
      pm disable-user --user 0 "$p" >/dev/null 2>&1 || true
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
  rish -c "pm enable --user 0 '$p' >/dev/null 2>&1; cmd appops set '$p' RUN_ANY_IN_BACKGROUND allow 2>/dev/null; cmd appops set '$p' RUN_IN_BACKGROUND allow 2>/dev/null"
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
