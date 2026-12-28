#!/usr/bin/env bash
# Forget and prune a stack's remote restic repository off-host, pinging Healthchecks.
# Expected to run under `sops exec-env docker/<stack>/sops.env`.
set -euo pipefail

usage() {
  echo "Usage: $0 <homelab|net> [--dry-run]" >&2
  exit 2
}

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || usage
stack="$1"
dry_run=false
if [ "$#" -eq 2 ]; then
  [ "$2" = "--dry-run" ] || usage
  dry_run=true
fi

case "$stack" in
  homelab) hc_domain="${NET_DOMAIN:?missing NET_DOMAIN}" ;;
  net) hc_domain="${PRIVATE_DOMAIN:?missing PRIVATE_DOMAIN}" ;;
  *) usage ;;
esac

export RESTIC_REPOSITORY="${BACKUP_S3_RESTIC_REPOSITORY:?missing BACKUP_S3_RESTIC_REPOSITORY}"
export RESTIC_PASSWORD="${REMOTE_RESTIC_PASSWORD:?missing REMOTE_RESTIC_PASSWORD}"
# Prefer dedicated off-host admin credentials when configured; fall back to BACKUP_AWS_* until split.
export AWS_ACCESS_KEY_ID="${BACKUP_PRUNE_AWS_ACCESS_KEY_ID:-${BACKUP_AWS_ACCESS_KEY_ID:?missing BACKUP_AWS_ACCESS_KEY_ID}}"
export AWS_SECRET_ACCESS_KEY="${BACKUP_PRUNE_AWS_SECRET_ACCESS_KEY:-${BACKUP_AWS_SECRET_ACCESS_KEY:?missing BACKUP_AWS_SECRET_ACCESS_KEY}}"

hc_uuid="${HEALTHCHECKS_RESTIC_REMOTE_PRUNE_UUID:?missing HEALTHCHECKS_RESTIC_REMOTE_PRUNE_UUID}"
hc_url="https://hc.${hc_domain}/ping/${hc_uuid}"

ping_hc() {
  local suffix="${1:-}"
  [ "$dry_run" = false ] || return 0
  # -q ignores ~/.curlrc; never print the ping URL.
  curl -q --silent --show-error --proto '=https' --fail     --connect-timeout 5 --max-time 15 --retry 3 --retry-delay 2     --output /dev/null --url "${hc_url}${suffix}"
}

command -v restic >/dev/null || {
  echo "error: restic not found in PATH (run: task setup:mise)" >&2
  exit 1
}

ping_hc "/start"
trap 'ping_hc "/fail" || true; exit 130' INT TERM

# Time-based retention protects append-only repos from snapshot-spam eviction.
args=(
  forget
  --prune
  --retry-lock 30m
  --group-by paths
  --keep-within 14d
  --keep-within-daily 14d
  --keep-within-weekly 1m
  --keep-within-monthly 1y
)
if [ "$dry_run" = true ]; then
  args+=(--dry-run)
fi

echo "Pruning restic repo for stack: $stack"
if restic "${args[@]}"; then
  trap - INT TERM
  ping_hc ""
else
  rc=$?
  trap - INT TERM
  ping_hc "/fail" || true
  exit "$rc"
fi
