#!/usr/bin/env bash
# Copy personal backups (iCloud photos/documents, and optionally iCloud Mail)
# from harambe to a local folder or external USB drive, skipping media files.
#
# Can be run via `task recovery:export-personal DEST=/Volumes/USB/export` (which
# loads CONFIG_DIR from sops.env to also grab iCloud Mail), or directly without
# sops to copy /mnt/storage/backup/icloud.
set -euo pipefail

usage() {
  cat >&2 <<EOF
Usage: $0 <dest-dir> [--host <ssh-host>] [--dry-run] [--skip-mail]

Copies personal data from harambe to <dest-dir>, excluding /mnt/storage/media:
  - /mnt/storage/backup/icloud  -> <dest-dir>/icloud-backup/
  - \${CONFIG_DIR}/icloud-mail   -> <dest-dir>/icloud-mail/ (when CONFIG_DIR is set)

Options:
  --host <ssh-host>  SSH target (default: harambe; e.g. user@10.1.2.4)
  --dry-run          Preview files and sizes without copying
  --skip-mail        Skip iCloud Mail archive even if CONFIG_DIR is set
EOF
  exit 2
}

die() {
  echo "error: $*" >&2
  exit 1
}

[ "$#" -ge 1 ] || usage

dest=""
host="harambe"
dry_run=false
skip_mail=false

while [ "$#" -gt 0 ]; do
  case "$1" in
    --host)
      [ "$#" -ge 2 ] || usage
      host="$2"
      shift 2
      ;;
    --dry-run)
      dry_run=true
      shift
      ;;
    --skip-mail)
      skip_mail=true
      shift
      ;;
    -h | --help)
      usage
      ;;
    -*)
      usage
      ;;
    *)
      [ -z "$dest" ] || usage
      dest="$1"
      shift
      ;;
  esac
done

[ -n "$dest" ] || usage

for cmd in ssh rsync; do
  command -v "$cmd" >/dev/null || die "missing required command: $cmd"
done

echo "Checking SSH connection to ${host}..."
if ! ssh -o BatchMode=no -o ConnectTimeout=10 "$host" true; then
  die "cannot connect to ${host} via SSH (try --host <username>@10.1.2.4 if 'harambe' is not in ~/.ssh/config)"
fi

# Verify /mnt/storage/backup/icloud exists on harambe.
if ! ssh "$host" 'test -d /mnt/storage/backup/icloud'; then
  die "/mnt/storage/backup/icloud not found on ${host} (check whether /mnt/storage is mounted)"
fi

include_mail=false
mail_dir=""
if [ "$skip_mail" = false ] && [ -n "${CONFIG_DIR:-}" ]; then
  mail_dir="${CONFIG_DIR}/icloud-mail"
  if printf '%s\n' "$mail_dir" | ssh "$host" 'IFS= read -r p && test -d "$p"'; then
    include_mail=true
  else
    echo "Note: ${mail_dir} not found on ${host}; skipping mail."
  fi
elif [ "$skip_mail" = false ]; then
  echo "Note: CONFIG_DIR not set; copying /mnt/storage/backup/icloud only (run via task recovery:export-personal to also include iCloud Mail)."
fi

echo
echo "Estimating remote sizes on ${host} (this may take a moment)..."
icloud_size="$(ssh "$host" 'du -sh /mnt/storage/backup/icloud 2>/dev/null | cut -f1' || echo "unknown")"
echo "  iCloud photos & documents (/mnt/storage/backup/icloud): ${icloud_size}"

if [ "$include_mail" = true ]; then
  mail_size="$(printf '%s\n' "$mail_dir" | ssh "$host" 'IFS= read -r p && du -sh "$p" 2>/dev/null | cut -f1' || echo "unknown")"
  echo "  iCloud Mail (${mail_dir}):                ${mail_size}"
fi

mkdir -p "$dest"
echo
echo "Destination free space (${dest}):"
df -h "$dest" | sed 's/^/  /'
echo

rsync_args=(-ah --progress --stats)
if [ "$dry_run" = true ]; then
  rsync_args+=(--dry-run)
  echo "=== DRY RUN (no files will be copied) ==="
fi

echo "Copying iCloud photos & documents -> ${dest}/icloud-backup/"
mkdir -p "${dest}/icloud-backup"
rsync "${rsync_args[@]}" "${host}:/mnt/storage/backup/icloud/" "${dest}/icloud-backup/"

if [ "$include_mail" = true ]; then
  echo
  echo "Copying iCloud Mail archive -> ${dest}/icloud-mail/"
  mkdir -p "${dest}/icloud-mail"
  rsync "${rsync_args[@]}" "${host}:${mail_dir}/" "${dest}/icloud-mail/"
fi

echo
if [ "$dry_run" = true ]; then
  echo "Dry run complete. Re-run without --dry-run to perform the copy."
else
  echo "Export complete. Summary:"
  du -sh "${dest}/icloud-backup" | sed 's/^/  /'
  if [ "$include_mail" = true ]; then
    du -sh "${dest}/icloud-mail" | sed 's/^/  /'
  fi
  echo
  echo "Open a few photos and documents in ${dest}/icloud-backup to verify before unplugging any servers."
fi
