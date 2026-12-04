#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

DEFAULT_DIR="/opt/beamhermit"
DEFAULT_REPO="vishwakesh/beamhermits"
INSTALL_DIR="${BEAMHERMIT_INSTALL_DIR:-$DEFAULT_DIR}"
RELEASE_REPO="${BEAMHERMIT_RELEASE_REPO:-$DEFAULT_REPO}"
RELEASE_TAG="${BEAMHERMIT_RELEASE_TAG:-}"
ASSUME_YES=0
ADVANCED=0
REPAIR=0
REPAIR_REQUESTED=0
CONFIRMED_INSTALL_DIR=""
CONFIG_LOADED_FROM=""
LOG_FILE=""
APP_STAGE=""
PREVIOUS_APP=""
APP_SWAPPED=0
WORK_DIR=""
CONFIG_PREVIOUS=""
CLI_UPDATED=0
CLI_PREVIOUS=""
VERSION_PREVIOUS=""

if command -v tput >/dev/null 2>&1; then
  BOLD="$(tput bold 2>/dev/null || true)"; GREEN="$(tput setaf 2 2>/dev/null || true)"
  YELLOW="$(tput setaf 3 2>/dev/null || true)"; RED="$(tput setaf 1 2>/dev/null || true)"
  RESET="$(tput sgr0 2>/dev/null || true)"
else BOLD="" GREEN="" YELLOW="" RED="" RESET=""; fi

info(){ printf '%b[beam-hermit]%b %s\n' "$GREEN" "$RESET" "$*"; }
warn(){ printf '%b[warning]%b %s\n' "$YELLOW" "$RESET" "$*" >&2; }
error(){ printf '%b[error]%b %s\n' "$RED" "$RESET" "$*" >&2; }
die(){ error "$*"; exit 1; }

read_prompt(){
  local prompt="$1"
  [[ -r /dev/tty ]] || die "Interactive input requires a terminal."
  REPLY=""
  IFS= read -r -p "$prompt " REPLY </dev/tty
}

usage(){
  cat <<'EOF'
Beam Hermit installer

Usage:
  curl -fsSL https://raw.githubusercontent.com/vishwakesh/beamhermits/main/install.sh | bash
  ./install.sh [--dir /opt/beamhermit] [--advanced] [--repair] [--yes]

  --dir DIR       Installation directory
  --advanced      Start the advanced configuration wizard
  --repair        Repair an existing installation
  --yes           Accept supported automatic dependency prompts
  --tag TAG       Install a specific GitHub release tag
  --repo OWNER/REPO  GitHub release repository override
  -h, --help      Show this help
EOF
}

while (($#)); do
  case "$1" in
    --dir) [[ $# -ge 2 ]] || die "--dir requires a directory."; INSTALL_DIR="$2"; shift 2;;
    --advanced) ADVANCED=1; shift;;
    --repair) REPAIR=1; REPAIR_REQUESTED=1; shift;;
    --yes) ASSUME_YES=1; shift;;
    --tag) [[ $# -ge 2 ]] || die "--tag requires a release tag."; RELEASE_TAG="$2"; shift 2;;
    --repo) [[ $# -ge 2 ]] || die "--repo requires OWNER/REPO."; RELEASE_REPO="$2"; shift 2;;
    -h|--help) usage; exit 0;;
    *) die "Unknown option: $1";;
  esac
done

if ((REPAIR_REQUESTED)); then CONFIRMED_INSTALL_DIR="$(realpath -m -- "$INSTALL_DIR")"; fi

confirm(){
  local prompt="$1" default="${2:-n}" answer
  if ((ASSUME_YES)); then return 0; fi
  read_prompt "$prompt" || true
  answer="$REPLY"
  answer="${answer:-$default}"
  [[ "$answer" =~ ^[Yy] ]]
}

load_existing_config(){
  local env_file="$INSTALL_DIR/config/beamhermit.env"
  [[ -f "$env_file" ]] || return 1
  set -a
  # shellcheck disable=SC1090
  . "$env_file"
  set +a
  CONFIG_LOADED_FROM="$(realpath -m -- "$INSTALL_DIR")"
  PANEL_PORT="${BEAMHERMIT_PANEL_PORT:-3001}"
  STORAGE_DIR="${BEAMHERMIT_STORAGE_ROOT:-$INSTALL_DIR/storage}"
  PANEL_CPUS="${BEAMHERMIT_PANEL_CPUS:-1.0}"
  PANEL_MEMORY="${BEAMHERMIT_PANEL_MEMORY:-1g}"
  MEDIA_CONCURRENCY="${BEAMHERMIT_MEDIA_CONCURRENCY:-1}"
  DOMAIN="${BEAMHERMIT_DOMAIN:-}"
  HTTPS="${BEAMHERMIT_HTTPS:-0}"
}

require_command(){
  command -v "$1" >/dev/null 2>&1
}

detect_diagnostics(){
  OS_ID=""; OS_VERSION=""; ARCH="$(uname -m)"
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_ID="${ID:-unknown}"
    OS_VERSION="${VERSION_ID:-unknown}"
  fi
  CPU_CORES="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
  MEM_KB="$(awk '/MemTotal/{print $2}' /proc/meminfo 2>/dev/null || echo 0)"
  MEM_MB=$((MEM_KB / 1024))
  DISK_KB="$(df -Pk / 2>/dev/null | awk 'NR==2{print $4}')"
  DISK_GB=$((DISK_KB / 1024 / 1024))
  case "$ARCH" in x86_64|amd64) ARCH="amd64";; aarch64|arm64) ARCH="arm64";; *) ARCH="$ARCH";; esac
}

print_banner(){
  printf '\n%b  Beam Hermit%b\n' "$BOLD$GREEN" "$RESET"
  printf '  Self-hosted infrastructure installer\n\n'
}

print_diagnostics(){
  printf '  OS:            %s %s\n' "$OS_ID" "$OS_VERSION"
  printf '  Architecture:  %s\n' "$ARCH"
  printf '  CPU cores:     %s\n' "$CPU_CORES"
  printf '  Memory:        %s MB\n' "$MEM_MB"
  printf '  Disk available:%s GB\n' " $DISK_GB"
  if require_command docker; then printf '  Docker:        installed\n'; else printf '  Docker:        missing\n'; fi
  if require_command docker && docker compose version >/dev/null 2>&1; then printf '  Compose:       available\n'; else printf '  Compose:       missing\n'; fi
  printf '\n'
}

check_support(){
  case "$OS_ID" in
    ubuntu)
      [[ "${OS_VERSION%%.*}" -ge 22 ]] || die "Ubuntu 22.04 or newer is required."
      ;;
    debian)
      [[ "${OS_VERSION%%.*}" -ge 12 ]] || die "Debian 12 or newer is required."
      ;;
    *) die "Unsupported OS '$OS_ID'. Beam Hermit currently supports Ubuntu 22.04+ and Debian 12+. Exiting.";;
  esac
  case "$ARCH" in amd64|arm64) ;; *) die "Unsupported architecture '$ARCH'. Beam Hermit currently supports amd64 and arm64.";; esac
  ((EUID==0)) || die "Run this installer as root or with sudo."
  ((MEM_MB>=2048)) || warn "Less than 2 GB RAM detected. Media processing and multiple services may be unstable."
  ((DISK_GB>=10)) || die "At least 10 GB of available disk space is required."
}

check_network(){
  require_command curl || return 2
  curl -fsSL --connect-timeout 8 "https://api.github.com" >/dev/null
}

check_port(){
  local port="$1"
  if require_command ss && ss -ltn "( sport = :$port )" 2>/dev/null | tail -n +2 | grep -q .; then
    return 1
  fi
  if ! require_command ss; then
    local port_hex
    port_hex="$(printf '%04X' "$port")"
    if awk -v port="$port_hex" 'NR>1 {split($2, endpoint, ":"); if (toupper(endpoint[2]) == port && $4 == "0A") found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; then
      return 1
    fi
  fi
  return 0
}

install_dependencies(){
  local docker_missing=0 missing=0 command_name
  if ! require_command docker || ! docker compose version >/dev/null 2>&1; then docker_missing=1; fi
  for command_name in curl openssl tar gzip sha256sum realpath ss; do
    if ! require_command "$command_name"; then missing=1; fi
  done
  if ((docker_missing == 0 && missing == 0)); then
    info "Docker, Docker Compose, and required system tools are available."
  else
    confirm "Docker/Compose or required system tools are missing. Install supported packages automatically? [y/N]" "n" || die "Installation dependencies are required."
  fi
  export DEBIAN_FRONTEND=noninteractive
  if ((docker_missing || missing)); then
    apt-get update
    apt-get install -y ca-certificates curl gnupg openssl iproute2 tar gzip coreutils
  fi
  if ((docker_missing)); then
    install -m 0755 -d /etc/apt/keyrings
    if [[ ! -e /etc/apt/keyrings/docker.gpg ]]; then
      curl -fsSL "https://download.docker.com/linux/$OS_ID/gpg" | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    fi
    chmod a+r /etc/apt/keyrings/docker.gpg
    cat >/etc/apt/sources.list.d/docker.list <<EOF
deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/$OS_ID $(. /etc/os-release; echo "$VERSION_CODENAME") stable
EOF
    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
  if ! docker info >/dev/null 2>&1; then
    systemctl enable --now docker || die "Docker daemon could not be started."
  fi
  docker compose version >/dev/null 2>&1 || die "Docker Compose plugin did not install correctly."
}

random_hex(){ openssl rand -hex 32; }
random_base64_key(){ openssl rand -base64 32 | tr -d '\n'; }

download_release(){
  local work="$1" tag="$2" out archive_url sha_url expected actual latest_release
  out="$work/app.tar.gz"
  mkdir -p "$work"
  if [[ -z "$tag" ]]; then
    latest_release="$(curl -fsSL "https://api.github.com/repos/$RELEASE_REPO/releases/latest" 2>/dev/null || true)"
    tag="$(printf '%s' "$latest_release" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n1)"
    if [[ -z "$tag" ]]; then
      warn "No published release was found; downloading the main branch from https://github.com/$RELEASE_REPO."
      archive_url="https://codeload.github.com/$RELEASE_REPO/tar.gz/refs/heads/main"
      curl -fsSL -o "$out" "$archive_url" || die "Could not download the main branch from https://github.com/$RELEASE_REPO."
      echo "main"
      return
    fi
  fi
  [[ -n "$tag" ]] || die "Could not determine the latest Beam Hermit release tag."

  archive_url="https://github.com/$RELEASE_REPO/releases/download/$tag/beamhermit-${tag}.tar.gz"
  if curl -fsSL -o "$out" "$archive_url"; then
    sha_url="https://github.com/$RELEASE_REPO/releases/download/$tag/beamhermit-${tag}.tar.gz.sha256"
    if curl -fsSL -o "$work/app.tar.gz.sha256" "$sha_url"; then
      expected="$(awk 'NR == 1 {print $1}' "$work/app.tar.gz.sha256")"
      actual="$(sha256sum "$out" | awk '{print $1}')"
      [[ "$expected" =~ ^[[:xdigit:]]{64}$ && "$expected" == "$actual" ]] \
        || die "Release archive checksum verification failed."
    else
      die "Release archive has no published SHA-256 checksum; refusing to install an unverifiable release."
    fi
  else
    warn "Release archive '$tag' was not found; downloading the GitHub tagged source archive over HTTPS."
    archive_url="https://codeload.github.com/$RELEASE_REPO/tar.gz/refs/tags/$tag"
    curl -fsSL -o "$out" "$archive_url"
  fi
  echo "$tag"
}

port_prompt(){
  local port="$1"
  if check_port "$port"; then echo "$port"; return; fi
  warn "Port $port is already in use."
  ((ASSUME_YES == 0)) || die "Port $port is unavailable; choose another port with --advanced."
  [[ -r /dev/tty ]] || die "Port $port is unavailable and no interactive terminal is available."
  while true; do
    read_prompt "Choose another web panel port [3001]" || die "Could not read a replacement panel port."
    port="$REPLY"
    port="${port:-3001}"
    [[ "$port" =~ ^[0-9]+$ ]] || continue
    check_port "$port" && { echo "$port"; return; }
    warn "Port $port is unavailable."
  done
}

wizard(){
  local choice
  printf '\n%bInstallation mode%b\n' "$BOLD" "$RESET"
  printf '  1) Quick installation\n'
  printf '  2) Advanced installation\n'
  printf '  3) Repair existing installation\n'
  printf '  4) Exit\n'
  read_prompt "Select [1]" || die "Could not read the installation mode."
  choice="$REPLY"
  choice="${choice:-1}"
  case "$choice" in
    1) ;;
    2) ADVANCED=1;;
    3) REPAIR=1; REPAIR_REQUESTED=1; CONFIRMED_INSTALL_DIR="$(realpath -m -- "$INSTALL_DIR")";;
    4) info "Exiting."; exit 0;;
    *) die "Invalid selection.";;
  esac

  if ((ADVANCED)); then
    read_prompt "Installation directory [$INSTALL_DIR]" || die "Could not read the installation directory."
    input_dir="$REPLY"
    INSTALL_DIR="$(realpath -m -- "${input_dir:-$INSTALL_DIR}")"
    if [[ -e "$INSTALL_DIR" && "$INSTALL_DIR" != "$CONFIRMED_INSTALL_DIR" ]]; then
      warn "An existing directory was selected: $INSTALL_DIR."
      confirm "Use this directory for installation or repair? [y/N]" "n" || die "Installation cancelled."
      REPAIR=1
      CONFIRMED_INSTALL_DIR="$INSTALL_DIR"
    fi
    if [[ -f "$INSTALL_DIR/config/beamhermit.env" && "$CONFIG_LOADED_FROM" != "$INSTALL_DIR" ]]; then
      load_existing_config
    fi
    read_prompt "Web panel port [${PANEL_PORT:-3001}]" || die "Could not read the web panel port."
    input_port="$REPLY"
    PANEL_PORT="${input_port:-${PANEL_PORT:-3001}}"
    read_prompt "Domain (leave blank for local HTTP) [${DOMAIN:-}]" || die "Could not read the domain."
    input_domain="$REPLY"
    DOMAIN="${input_domain:-${DOMAIN:-}}"
    read_prompt "Enable HTTPS with Caddy? [y/N]" || die "Could not read the HTTPS setting."
    https_answer="$REPLY"
    HTTPS="${HTTPS:-0}"
    [[ "$https_answer" =~ ^[Yy] ]] && HTTPS=1
    read_prompt "Storage directory [${STORAGE_DIR:-$INSTALL_DIR/storage}]" || die "Could not read the storage directory."
    input_storage="$REPLY"
    STORAGE_DIR="${input_storage:-${STORAGE_DIR:-$INSTALL_DIR/storage}}"
    read_prompt "Panel CPU limit [${PANEL_CPUS:-1.0}]" || die "Could not read the panel CPU limit."
    input_cpus="$REPLY"
    PANEL_CPUS="${input_cpus:-${PANEL_CPUS:-1.0}}"
    read_prompt "Panel memory limit [${PANEL_MEMORY:-1g}]" || die "Could not read the panel memory limit."
    input_memory="$REPLY"
    PANEL_MEMORY="${input_memory:-${PANEL_MEMORY:-1g}}"
    read_prompt "Media concurrency value (reserved; no worker yet) [${MEDIA_CONCURRENCY:-1}]" || die "Could not read the media concurrency value."
    input_concurrency="$REPLY"
    MEDIA_CONCURRENCY="${input_concurrency:-${MEDIA_CONCURRENCY:-1}}"
  else
    PANEL_PORT="${PANEL_PORT:-3001}"
    DOMAIN="${DOMAIN:-}"
    HTTPS="${HTTPS:-0}"
    STORAGE_DIR="${STORAGE_DIR:-$INSTALL_DIR/storage}"
    PANEL_CPUS="${PANEL_CPUS:-1.0}"
    PANEL_MEMORY="${PANEL_MEMORY:-1g}"
    MEDIA_CONCURRENCY="${MEDIA_CONCURRENCY:-1}"
  fi
  [[ "$PANEL_PORT" =~ ^[0-9]+$ ]] && ((PANEL_PORT >= 1 && PANEL_PORT <= 65535)) || die "Panel port must be between 1 and 65535."
  [[ "$PANEL_CPUS" =~ ^[0-9]+([.][0-9]+)?$ ]] && awk -v value="$PANEL_CPUS" 'BEGIN{exit !(value>0)}' || die "Panel CPU limit must be a positive number."
  [[ "$PANEL_MEMORY" =~ ^[0-9]+([.][0-9]+)?[kKmMgG]?$ ]] && awk -v value="$PANEL_MEMORY" 'BEGIN{gsub(/[kKmMgG]/,"",value); exit !(value>0)}' || die "Panel memory limit must be a positive number with optional K, M, or G suffix."
  [[ "$MEDIA_CONCURRENCY" =~ ^[1-9][0-9]*$ ]] && ((MEDIA_CONCURRENCY <= 16)) || die "Media concurrency value must be between 1 and 16."
  if [[ -n "$DOMAIN" ]]; then
    [[ "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(\.([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?))*$ ]] || die "Enter a valid DNS hostname for the domain."
  fi
  ((HTTPS == 0)) || [[ -n "$DOMAIN" ]] || die "HTTPS requires a configured domain name."
  [[ "$INSTALL_DIR" == /* && "$STORAGE_DIR" == /* ]] || die "Installation and storage directories must be absolute paths."
  [[ "$INSTALL_DIR$STORAGE_DIR" != *"'"* && "$INSTALL_DIR$STORAGE_DIR" != *$'\n'* ]] || die "Installation and storage paths cannot contain apostrophes or newlines."
  [[ "$INSTALL_DIR$STORAGE_DIR" != *:* ]] || die "Installation and storage paths cannot contain colons."
  INSTALL_DIR="$(realpath -m -- "$INSTALL_DIR")"
  STORAGE_DIR="$(realpath -m -- "$STORAGE_DIR")"
  case "$INSTALL_DIR" in /|/usr|/etc|/home|/root|/opt) die "Choose a dedicated installation directory, not a system directory.";; esac
  case "$INSTALL_DIR" in /usr/*|/etc/*|/home/*|/root/*) die "Installation under protected system or home directories is not supported.";; esac
  [[ "$STORAGE_DIR" != "/" && "$INSTALL_DIR" != "$STORAGE_DIR/"* ]] || die "Storage cannot be the filesystem root or a parent of the installation directory."
  [[ "$STORAGE_DIR" != "$INSTALL_DIR" ]] || die "Use a separate storage directory instead of the installation directory itself."
  if ((REPAIR == 0)); then PANEL_PORT="$(port_prompt "$PANEL_PORT")"; fi
  if ((HTTPS == 1 && REPAIR == 0)); then
    check_port 80 || die "Port 80 is already in use; stop its service before enabling Caddy HTTPS."
    check_port 443 || die "Port 443 is already in use; stop its service before enabling Caddy HTTPS."
  fi
}

copy_source(){
  local work="$1"
  APP_STAGE="$(mktemp -d "$INSTALL_DIR/.app.new.XXXXXX")"
  if [[ -n "${BEAMHERMIT_LOCAL_SOURCE:-}" && -d "$BEAMHERMIT_LOCAL_SOURCE" ]]; then
    info "Using local source for repair/test installation."
    mkdir -p "$APP_STAGE"
    tar -C "$BEAMHERMIT_LOCAL_SOURCE" --exclude='.git' --exclude='node_modules' --exclude='dist' --exclude='.env' --exclude='**/.env' --exclude='.env.local' --exclude='.env.production' --exclude='**/.env.local' --exclude='**/.env.production' --exclude='coverage' -cf - . | tar -C "$APP_STAGE" -xf -
  else
    mkdir -p "$work/extract"
    tar -xzf "$work/app.tar.gz" -C "$work/extract"
    local top="" entry_count
    entry_count="$(find "$work/extract" -mindepth 1 -maxdepth 1 -print | wc -l)"
    if [[ "$entry_count" == 1 ]]; then
      top="$(find "$work/extract" -mindepth 1 -maxdepth 1 -type d -print -quit)"
    fi
    mkdir -p "$APP_STAGE"
    if [[ -n "$top" ]]; then cp -a "$top"/. "$APP_STAGE"/
    else cp -a "$work/extract"/. "$APP_STAGE"/
    fi
  fi
  chmod 0755 "$APP_STAGE"
}

write_config(){
  local env_file="$INSTALL_DIR/config/beamhermit.env"
  local docker_gid
  mkdir -p "$INSTALL_DIR"/{app,config,data,storage,backups,logs,temp} "$STORAGE_DIR"/{db,bots,file-blobs,backups,tmp}
  chown 1000:1000 "$STORAGE_DIR" "$STORAGE_DIR"/{db,bots,file-blobs,backups,tmp}
  chmod 0750 "$STORAGE_DIR" "$STORAGE_DIR"/{db,bots,file-blobs,backups,tmp}
  docker_gid="$(stat -c '%g' /var/run/docker.sock 2>/dev/null || echo 999)"
  local setup_key encryption_key runner_token
  if [[ -f "$env_file" ]]; then
    CONFIG_PREVIOUS="$env_file.backup.$(date +%Y%m%d%H%M%S)"
    cp -a "$env_file" "$CONFIG_PREVIOUS"
  fi
  setup_key="${BEAMHERMIT_SETUP_KEY:-$(random_hex)}"
  encryption_key="${BEAMHERMIT_ENCRYPTION_KEY:-$(random_base64_key)}"
  runner_token="${BEAMHERMIT_RUNNER_TOKEN:-$(random_hex)}"
  local origin_host origin
  origin_host="$DOMAIN"
  if [[ -z "$origin_host" ]]; then origin_host="$(hostname -I 2>/dev/null | awk '{print $1}')"; fi
  origin_host="${origin_host:-127.0.0.1}"
  local origin="http://$origin_host:$PANEL_PORT"
  ((HTTPS)) && origin="https://$DOMAIN"
  cat >"$env_file" <<EOF
NODE_ENV=production
HOST=0.0.0.0
PORT=3001
TRUST_PROXY=true
BEAMHERMIT_SETUP_KEY='$setup_key'
BEAMHERMIT_ENCRYPTION_KEY='$encryption_key'
RUNNER_TOKEN='$runner_token'
BEAMHERMIT_STORAGE_ROOT='$STORAGE_DIR'
BEAMHERMIT_DATABASE_PATH='$STORAGE_DIR/db/beamhermit.sqlite'
BEAMHERMIT_BOT_ROOT='$STORAGE_DIR/bots'
BEAMHERMIT_BLOB_ROOT='$STORAGE_DIR/file-blobs'
BEAMHERMIT_BACKUP_ROOT='$STORAGE_DIR/backups'
BEAMHERMIT_MAX_FILE_BYTES=1073741824
BEAMHERMIT_MAX_STORAGE_BYTES=107374182400
BEAMHERMIT_MAX_BOT_ZIP_BYTES=262144000
BEAMHERMIT_SESSION_DAYS=7
BEAMHERMIT_PANEL_PORT=$PANEL_PORT
BEAMHERMIT_BIND_ADDRESS=$([[ "$HTTPS" -eq 1 ]] && echo 127.0.0.1 || echo 0.0.0.0)
BEAMHERMIT_PANEL_CPUS='$PANEL_CPUS'
BEAMHERMIT_PANEL_MEMORY='$PANEL_MEMORY'
BEAMHERMIT_MEDIA_CONCURRENCY=$MEDIA_CONCURRENCY
DOCKER_GID=$docker_gid
BEAMHERMIT_DOMAIN='$DOMAIN'
BEAMHERMIT_HTTPS=$HTTPS
BEAMHERMIT_CONFIG_DIR='$INSTALL_DIR/config'
NODEBASE_HOST_DATA_ROOT='$STORAGE_DIR'
NODEBASE_STORAGE_ROOT='$STORAGE_DIR'
NODEBASE_DATABASE_PATH='$STORAGE_DIR/db/beamhermit.sqlite'
NODEBASE_BOT_ROOT='$STORAGE_DIR/bots'
NODEBASE_BLOB_ROOT='$STORAGE_DIR/file-blobs'
NODEBASE_BACKUP_ROOT='$STORAGE_DIR/backups'
NODEBASE_SETUP_KEY='$setup_key'
NODEBASE_ENCRYPTION_KEY='$encryption_key'
FRONTEND_ORIGIN=$origin
RUNNER_URL=http://runner:3099
LOG_LEVEL=info
EOF
  chmod 0600 "$env_file"

  cat >"$INSTALL_DIR/config/Caddyfile" <<EOF
${DOMAIN:-localhost} {
  reverse_proxy panel:3001
  encode zstd gzip
}
EOF
}

prepare_compose(){
  cp -a "$INSTALL_DIR/app/docker-compose.yml" "$INSTALL_DIR/docker-compose.yml"
  cd "$INSTALL_DIR"
  docker compose --env-file "$INSTALL_DIR/config/beamhermit.env" -f "$INSTALL_DIR/docker-compose.yml" config >/dev/null
}

start_services(){
  cd "$INSTALL_DIR"
  local profiles=""
  ((HTTPS)) && profiles="--profile https"
  # shellcheck disable=SC2086
  docker compose --env-file "$INSTALL_DIR/config/beamhermit.env" -f "$INSTALL_DIR/docker-compose.yml" $profiles up -d --build
}

health_check(){
  local url="http://127.0.0.1:$PANEL_PORT/api/health"
  for _ in $(seq 1 60); do
    if curl -fsS "$url" >/dev/null 2>&1; then
      info "Health check passed: $url"
      return 0
    fi
    sleep 2
  done
  docker compose --env-file "$INSTALL_DIR/config/beamhermit.env" -f "$INSTALL_DIR/docker-compose.yml" ps >&2
  die "Beam Hermit did not become healthy. Run: beamhermit logs"
}

install_cli(){
  mkdir -p "$INSTALL_DIR/bin"
  local cli="$INSTALL_DIR/bin/beamhermit" version="$INSTALL_DIR/VERSION"
  [[ ! -f "$cli" ]] || { CLI_PREVIOUS="$WORK_DIR/beamhermit.previous"; cp -a "$cli" "$CLI_PREVIOUS"; }
  [[ ! -f "$version" ]] || { VERSION_PREVIOUS="$WORK_DIR/VERSION.previous"; cp -a "$version" "$VERSION_PREVIOUS"; }
  CLI_UPDATED=1
  cp -a "$INSTALL_DIR/app/scripts/beamhermit" "$WORK_DIR/beamhermit.new"
  chmod 0755 "$WORK_DIR/beamhermit.new"
  mv -f -- "$WORK_DIR/beamhermit.new" "$cli"
  ln -sfn "$INSTALL_DIR/bin/beamhermit" /usr/local/bin/beamhermit
  ln -sfn "$INSTALL_DIR/bin/beamhermit" /usr/local/bin/bh
  cat >"$WORK_DIR/VERSION.new" <<EOF
${RELEASE_TAG:-source}
EOF
  mv -f -- "$WORK_DIR/VERSION.new" "$version"
}

cleanup(){
  local status=$?
  if ((APP_SWAPPED)) && [[ -n "$PREVIOUS_APP" && -d "$PREVIOUS_APP" ]]; then
    warn "Installation failed; restoring the previous application source."
    rm -rf -- "$INSTALL_DIR/app"
    mv -- "$PREVIOUS_APP" "$INSTALL_DIR/app"
    cp -a "$INSTALL_DIR/app/docker-compose.yml" "$INSTALL_DIR/docker-compose.yml" 2>/dev/null || true
    [[ -n "$CONFIG_PREVIOUS" && -f "$CONFIG_PREVIOUS" ]] && cp -a "$CONFIG_PREVIOUS" "$INSTALL_DIR/config/beamhermit.env"
    if ((CLI_UPDATED)); then
      if [[ -n "$CLI_PREVIOUS" && -f "$CLI_PREVIOUS" ]]; then cp -a "$CLI_PREVIOUS" "$INSTALL_DIR/bin/beamhermit"
      else rm -f -- "$INSTALL_DIR/bin/beamhermit"
      fi
      if [[ -n "$VERSION_PREVIOUS" && -f "$VERSION_PREVIOUS" ]]; then cp -a "$VERSION_PREVIOUS" "$INSTALL_DIR/VERSION"
      else rm -f -- "$INSTALL_DIR/VERSION"
      fi
    fi
    if command -v docker >/dev/null 2>&1 && [[ -f "$INSTALL_DIR/docker-compose.yml" ]]; then
      docker compose --env-file "$INSTALL_DIR/config/beamhermit.env" -f "$INSTALL_DIR/docker-compose.yml" up -d --build || true
    fi
  fi
  [[ -n "$APP_STAGE" && -d "$APP_STAGE" ]] && rm -rf -- "$APP_STAGE"
  [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] && rm -rf -- "$WORK_DIR"
  exit "$status"
}

summary(){
  printf '\n%bInstallation complete%b\n' "$BOLD$GREEN" "$RESET"
  printf '  Directory:  %s\n' "$INSTALL_DIR"
  printf '  Panel URL:  %s\n' "$([[ -n "$DOMAIN" && "$HTTPS" -eq 1 ]] && echo "https://$DOMAIN" || echo "http://$(hostname -I 2>/dev/null | awk '{print $1}'):${PANEL_PORT:-3001}")"
  printf '  CLI:        beamhermit / bh\n'
  printf '  Setup key:  stored in %s/config/beamhermit.env\n' "$INSTALL_DIR"
  printf '  Logs:       beamhermit logs\n'
  printf '\n'
}

main(){
  print_banner
  detect_diagnostics
  print_diagnostics
  check_support
  if [[ -d "$INSTALL_DIR" && $REPAIR -eq 0 ]]; then
    warn "Existing Beam Hermit installation detected at $INSTALL_DIR."
    if ! confirm "Repair it instead of replacing it? [y/N]" "n"; then
      die "Installation cancelled."
    fi
    REPAIR=1
    CONFIRMED_INSTALL_DIR="$(realpath -m -- "$INSTALL_DIR")"
  fi
  if [[ $REPAIR -eq 1 && -f "$INSTALL_DIR/config/beamhermit.env" ]]; then
    load_existing_config
    if ((ADVANCED)); then wizard; fi
  else
    wizard
  fi
  INSTALL_DIR="$(realpath -m -- "$INSTALL_DIR")"
  STORAGE_DIR="$(realpath -m -- "${STORAGE_DIR:-$INSTALL_DIR/storage}")"
  [[ "$INSTALL_DIR$STORAGE_DIR" != *:* && "$INSTALL_DIR$STORAGE_DIR" != *"'"* && "$INSTALL_DIR$STORAGE_DIR" != *$'\n'* ]] || die "Installation and storage paths contain unsupported characters."
  case "$INSTALL_DIR" in /|/usr|/etc|/home|/root|/opt) die "Choose a dedicated installation directory, not a system directory.";; esac
  case "$INSTALL_DIR" in /usr/*|/etc/*|/home/*|/root/*) die "Installation under protected system or home directories is not supported.";; esac
  [[ "$STORAGE_DIR" != "/" && "$INSTALL_DIR" != "$STORAGE_DIR/"* ]] || die "Storage cannot be the filesystem root or a parent of the installation directory."
  [[ "$STORAGE_DIR" != "$INSTALL_DIR" ]] || die "Use a separate storage directory instead of the installation directory itself."
  if [[ -e "$INSTALL_DIR" && "$INSTALL_DIR" != "$CONFIRMED_INSTALL_DIR" ]]; then
    warn "An existing directory was selected: $INSTALL_DIR."
    confirm "Use this directory for installation or repair? [y/N]" "n" || die "Installation cancelled."
    REPAIR=1
    CONFIRMED_INSTALL_DIR="$INSTALL_DIR"
  fi
  if [[ -f "$INSTALL_DIR/config/beamhermit.env" && "$CONFIG_LOADED_FROM" != "$INSTALL_DIR" ]]; then
    load_existing_config
    STORAGE_DIR="$(realpath -m -- "${STORAGE_DIR:-$INSTALL_DIR/storage}")"
  fi
  install_dependencies
  check_network || die "Network connectivity is required to download releases."
  mkdir -p "$INSTALL_DIR/logs"
  LOG_FILE="$INSTALL_DIR/logs/install.log"
  exec > >(tee -a "$LOG_FILE") 2>&1
  WORK_DIR="$(mktemp -d)"
  trap cleanup EXIT
  if [[ -n "${BEAMHERMIT_LOCAL_SOURCE:-}" && -d "$BEAMHERMIT_LOCAL_SOURCE" ]]; then
    :
  else
    RELEASE_TAG="$(download_release "$WORK_DIR" "$RELEASE_TAG")"
  fi
  copy_source "$WORK_DIR"
  if [[ -d "$INSTALL_DIR/app" ]]; then
    PREVIOUS_APP="$INSTALL_DIR/.app.previous.$(date +%Y%m%d%H%M%S).$$"
    [[ ! -e "$PREVIOUS_APP" ]] || die "Could not create a unique rollback location."
    mv -- "$INSTALL_DIR/app" "$PREVIOUS_APP"
    APP_SWAPPED=1
  fi
  mv -- "$APP_STAGE" "$INSTALL_DIR/app"
  APP_STAGE=""
  write_config
  prepare_compose
  start_services
  health_check
  install_cli
  if [[ -n "$PREVIOUS_APP" && -d "$PREVIOUS_APP" ]]; then rm -rf -- "$PREVIOUS_APP"; fi
  APP_SWAPPED=0
  summary
}

main
