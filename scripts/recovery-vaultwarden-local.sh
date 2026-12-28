#!/usr/bin/env bash
# Restore the latest Vaultwarden backup from Cloudflare R2 and serve it locally
# on 127.0.0.1 using local Docker (no SSH to harambe, no LAN DNS, no Traefik).
#
# Expected to run under `sops exec-env docker/homelab/sops.env` (except `--stop`).
set -euo pipefail

# Always target the local machine's Docker daemon, never a remote DOCKER_HOST.
unset DOCKER_HOST

CONTAINER_NAME="vaultwarden-local-recovery"
VOLUME_NAME="vaultwarden-local-recovery"
BACKUP_IMAGE="ttionya/vaultwarden-backup:1.27.3"
SERVER_IMAGE="vaultwarden/server:1.37.5"

usage() {
  cat >&2 <<EOF
Usage:
  $0 [--port <port>]    Restore latest R2 backup and start Vaultwarden on http://127.0.0.1:<port> (default: 8080)
  $0 --stop             Stop local recovery Vaultwarden and delete its temporary data volume
EOF
  exit 2
}

die() {
  echo "error: $*" >&2
  exit 1
}

port="8080"
action="start"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --port)
      [ "$#" -ge 2 ] || usage
      port="$2"
      shift 2
      ;;
    --stop)
      action="stop"
      shift
      ;;
    -h | --help)
      usage
      ;;
    *)
      usage
      ;;
  esac
done

command -v docker >/dev/null || die "docker not found in PATH"
docker info >/dev/null 2>&1 || die "local Docker daemon is not running (start Docker Desktop / OrbStack / Docker first)"

if [ "$action" = "stop" ]; then
  echo "Stopping and removing $CONTAINER_NAME..."
  docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  if docker volume inspect "$VOLUME_NAME" >/dev/null 2>&1; then
    echo "Deleting temporary volume $VOLUME_NAME..."
    docker volume rm "$VOLUME_NAME" >/dev/null
  fi
  echo "Local Vaultwarden recovery cleanup complete."
  exit 0
fi

case "$port" in
  '' | *[!0-9]*) die "port must be numeric: $port" ;;
esac
if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
  die "port out of range: $port"
fi

# Validate required secrets from sops.env without printing them.
: "${VAULTWARDEN_BACKUP_R2_BUCKET:?missing VAULTWARDEN_BACKUP_R2_BUCKET (run via task recovery:vaultwarden-local or sops exec-env)}"
: "${VAULTWARDEN_BACKUP_R2_ACCESS_KEY_ID:?missing VAULTWARDEN_BACKUP_R2_ACCESS_KEY_ID}"
: "${VAULTWARDEN_BACKUP_R2_SECRET_ACCESS_KEY:?missing VAULTWARDEN_BACKUP_R2_SECRET_ACCESS_KEY}"
: "${VAULTWARDEN_BACKUP_R2_ACCOUNT_ID:?missing VAULTWARDEN_BACKUP_R2_ACCOUNT_ID}"
: "${VAULTWARDEN_BACKUP_ZIP_PASSWORD:?missing VAULTWARDEN_BACKUP_ZIP_PASSWORD}"

export RCLONE_REMOTE_NAME="vaultwarden"
export RCLONE_REMOTE_DIR="/${VAULTWARDEN_BACKUP_R2_BUCKET}/"
export RCLONE_CONFIG_VAULTWARDEN_TYPE="s3"
export RCLONE_CONFIG_VAULTWARDEN_PROVIDER="Cloudflare"
export RCLONE_CONFIG_VAULTWARDEN_ACCESS_KEY_ID="$VAULTWARDEN_BACKUP_R2_ACCESS_KEY_ID"
export RCLONE_CONFIG_VAULTWARDEN_SECRET_ACCESS_KEY="$VAULTWARDEN_BACKUP_R2_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_VAULTWARDEN_REGION="auto"
export RCLONE_CONFIG_VAULTWARDEN_ENDPOINT="https://${VAULTWARDEN_BACKUP_R2_ACCOUNT_ID}.r2.cloudflarestorage.com"
export RCLONE_CONFIG_VAULTWARDEN_ACL="private"
export RCLONE_CONFIG_VAULTWARDEN_NO_CHECK_BUCKET="true"
export ZIP_PASSWORD="$VAULTWARDEN_BACKUP_ZIP_PASSWORD"
export DATA_DIR="/bitwarden/data"

# Start from a clean container and volume so repeated runs are idempotent.
docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
docker volume rm "$VOLUME_NAME" >/dev/null 2>&1 || true
docker volume create "$VOLUME_NAME" >/dev/null

echo "Downloading and verifying latest Vaultwarden backup from Cloudflare R2..."
# Pass secrets with `-e VAR` (value inherited from environment, not exposed in argv).
docker run --rm \
  -e RCLONE_REMOTE_NAME \
  -e RCLONE_REMOTE_DIR \
  -e RCLONE_CONFIG_VAULTWARDEN_TYPE \
  -e RCLONE_CONFIG_VAULTWARDEN_PROVIDER \
  -e RCLONE_CONFIG_VAULTWARDEN_ACCESS_KEY_ID \
  -e RCLONE_CONFIG_VAULTWARDEN_SECRET_ACCESS_KEY \
  -e RCLONE_CONFIG_VAULTWARDEN_REGION \
  -e RCLONE_CONFIG_VAULTWARDEN_ENDPOINT \
  -e RCLONE_CONFIG_VAULTWARDEN_ACL \
  -e RCLONE_CONFIG_VAULTWARDEN_NO_CHECK_BUCKET \
  -e ZIP_PASSWORD \
  -e DATA_DIR \
  -v "${VOLUME_NAME}:/bitwarden/data" \
  --entrypoint sh \
  "$BACKUP_IMAGE" \
  -euc '
    mkdir -p /config/rclone /bitwarden/restore
    printf "[vaultwarden]\n" > /config/rclone/rclone.conf
    file=$(rclone lsf "vaultwarden:${RCLONE_REMOTE_DIR}" --include "backup.*.7z" | sort | tail -n 1)
    test -n "$file" || { echo "error: no backup.*.7z found in R2 bucket" >&2; exit 1; }
    echo "Restoring: $file"
    rclone copy "vaultwarden:${RCLONE_REMOTE_DIR}${file}" /bitwarden/restore
    /app/entrypoint.sh restore --force-restore --zip-file "$file" --password "$ZIP_PASSWORD"
    test -f /bitwarden/data/rsa_key.pem
    test -d /bitwarden/data/attachments
    test "$(sqlite3 /bitwarden/data/db.sqlite3 "PRAGMA integrity_check")" = ok
    sqlite3 /bitwarden/data/db.sqlite3 "SELECT \"users: \" || count(*) FROM users; SELECT \"ciphers: \" || count(*) FROM ciphers;"
  '

echo "Starting local Vaultwarden on http://127.0.0.1:${port}..."
docker run -d \
  --name "$CONTAINER_NAME" \
  -p "127.0.0.1:${port}:80" \
  -e "DOMAIN=http://127.0.0.1:${port}" \
  -e "SIGNUPS_ALLOWED=false" \
  -v "${VOLUME_NAME}:/data" \
  "$SERVER_IMAGE" >/dev/null

ready=false
for _ in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:${port}/alive" >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 1
done

if [ "$ready" != true ]; then
  docker logs --tail 30 "$CONTAINER_NAME" >&2 || true
  die "Vaultwarden did not become ready on http://127.0.0.1:${port}"
fi

cat <<EOF

Vaultwarden recovery server is running (bound to localhost only):

  URL: http://127.0.0.1:${port}

Next steps:
  1. Open http://127.0.0.1:${port} in a browser.
  2. Sign in with your email and Master Password.
     Note: YubiKey WebAuthn 2FA is bound to the original domain and will not
     work on 127.0.0.1 — use your 2FA Recovery Code (or TOTP code) instead.
  3. Export the vault: Tools -> Export Vault -> .json (recommended) or .csv,
     then import it into your own Bitwarden / password manager account.
  4. When done, wipe this temporary local copy:
       task recovery:vaultwarden-local-stop
EOF
