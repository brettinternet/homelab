#!/bin/sh
# Create consistent point-in-time SQLite snapshots before restic runs.
set -eu
umask 077

out_dir="/data/sqlite-backups"
mkdir -p "$out_dir"
chmod 700 "$out_dir"

for rel in "$@"; do
  src="/data/$rel"
  [ -f "$src" ] || continue
  dst="$out_dir/$rel"
  mkdir -p "$(dirname "$dst")"
  tmp="$dst.tmp"
  rm -f "$tmp"
  owner="$(stat -c '%u:%g' "$src")"
  sqlite3 "$src" ".timeout 30000" ".backup '$tmp'"
  # Restore ownership if sqlite3 created or touched WAL/SHM sidecars as root.
  for sidecar in "$src-wal" "$src-shm"; do
    [ -e "$sidecar" ] && chown "$owner" "$sidecar"
  done
  mv "$tmp" "$dst"
done
