#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

if [[ "${PREFIX:-}" != */com.termux/files/usr ]]; then
  printf 'This installer must be run inside the Termux app.\n' >&2
  exit 1
fi

STATE_DIR="$HOME/.local/share/beamhermit"
APP_DIR="$STATE_DIR/app"
STAGE_DIR=""
PREVIOUS_DIR=""
ARCHIVE=""
WAS_RUNNING=0

cleanup() {
  local status=$?
  trap - EXIT
  [[ -n "$ARCHIVE" && -f "$ARCHIVE" ]] && rm -f -- "$ARCHIVE"
  if ((status != 0)) && [[ -n "$PREVIOUS_DIR" && -d "$PREVIOUS_DIR" ]]; then
    [[ ! -d "$APP_DIR" ]] || rm -rf -- "$APP_DIR"
    mv -- "$PREVIOUS_DIR" "$APP_DIR"
    if ((WAS_RUNNING)); then
      "$APP_DIR/termux/beamhermit" start || printf 'Could not restart the previous Beam Hermit version.\n' >&2
    fi
  elif [[ -n "$PREVIOUS_DIR" && -d "$PREVIOUS_DIR" ]]; then
    rm -rf -- "$PREVIOUS_DIR"
  fi
  [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]] && rm -rf -- "$STAGE_DIR"
  exit "$status"
}
trap cleanup EXIT

command -v pkg >/dev/null 2>&1 || {
  printf 'Termux package manager (pkg) is unavailable.\n' >&2
  exit 1
}

pkg update -y
pkg install -y ca-certificates curl coreutils procps make clang python nodejs-lts openssl

node_major="$(node -p 'Number(process.versions.node.split(".")[0])')"
((node_major >= 22)) || {
  printf 'Node.js 22 or newer is required; found %s.\n' "$(node --version)" >&2
  exit 1
}

mkdir -p "$STATE_DIR"
STAGE_DIR="$(mktemp -d "$STATE_DIR/.app.new.XXXXXX")"
ARCHIVE="$STAGE_DIR/source.tar.gz"

curl -fsSL --retry 3 \
  https://codeload.github.com/vishwakesh/beamhermits/tar.gz/refs/heads/main \
  -o "$ARCHIVE"
tar -xzf "$ARCHIVE" -C "$STAGE_DIR" --strip-components=1
rm -f -- "$ARCHIVE"
ARCHIVE=""

cd "$STAGE_DIR"
npm ci --no-audit --no-fund
npm run build -w frontend
npm run build -w backend

mkdir -p "$STATE_DIR/config" "$STATE_DIR/storage"/{db,bots,file-blobs,backups} "$STATE_DIR/logs"
config_file="$STATE_DIR/config/beamhermit.env"
if [[ ! -f "$config_file" ]]; then
  setup_key="$(openssl rand -hex 32)"
  encryption_key="$(openssl rand -base64 32 | tr -d '\n')"
  cat >"$config_file" <<EOF
NODE_ENV=production
HOST=127.0.0.1
PORT=3001
NODEBASE_SETUP_KEY=$setup_key
NODEBASE_ENCRYPTION_KEY=$encryption_key
NODEBASE_STORAGE_ROOT=$STATE_DIR/storage
NODEBASE_DATABASE_PATH=$STATE_DIR/storage/db/beamhermit.sqlite
NODEBASE_BOT_ROOT=$STATE_DIR/storage/bots
NODEBASE_BLOB_ROOT=$STATE_DIR/storage/file-blobs
NODEBASE_BACKUP_ROOT=$STATE_DIR/storage/backups
NODEBASE_STATIC_DIR=$APP_DIR/frontend/dist
FRONTEND_ORIGIN=http://127.0.0.1:3001
EOF
  chmod 600 "$config_file"
fi

if [[ -d "$APP_DIR" ]]; then
  port="$(sed -n 's/^PORT=//p' "$config_file" | head -n1)"
  port="${port:-3001}"
  if curl -fsS "http://127.0.0.1:$port/api/health" >/dev/null 2>&1; then
    WAS_RUNNING=1
  fi
  "$APP_DIR/termux/beamhermit" stop
  PREVIOUS_DIR="$STATE_DIR/.app.previous.$$"
  mv -- "$APP_DIR" "$PREVIOUS_DIR"
fi
mv -- "$STAGE_DIR" "$APP_DIR"
STAGE_DIR=""

chmod 0755 "$APP_DIR/termux/beamhermit"
ln -sfn "$APP_DIR/termux/beamhermit" "$PREFIX/bin/beamhermit"

if ! beamhermit start; then
  printf 'The panel did not start. Inspect logs with: beamhermit logs\n' >&2
  exit 1
fi
if [[ -n "$PREVIOUS_DIR" && -d "$PREVIOUS_DIR" ]]; then
  rm -rf -- "$PREVIOUS_DIR"
  PREVIOUS_DIR=""
fi

printf '\nBeam Hermit is installed and running in Termux.\n'
printf 'Open:      http://127.0.0.1:3001\n'
printf 'Setup key: %s\n' "$(sed -n 's/^NODEBASE_SETUP_KEY=//p' "$config_file")"
printf 'Commands:  beamhermit status | stop | start | logs | update\n'
printf 'Data:      %s/storage\n' "$STATE_DIR"
printf 'Bot execution requires a Docker runner on a separate Linux host.\n'
