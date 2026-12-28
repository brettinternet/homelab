#!/bin/sh
# Dump PostgreSQL databases atomically for restic to pick up.
set -eu
umask 077

out_dir="/backups"
mkdir -p "$out_dir"
chmod 700 "$out_dir"

dump_db() {
  host="$1"
  user="$2"
  db="$3"
  pass_file="$4"
  tmp="$out_dir/$db.sql.tmp"
  rm -f "$tmp"
  PGPASSWORD="$(cat "$pass_file")" pg_dump -h "$host" -U "$user" -d "$db" --no-owner >"$tmp"
  mv "$tmp" "$out_dir/$db.sql"
}

dump_db atuin-postgres "$ATUIN_DB_USERNAME" atuin /run/secrets/atuin_db_password
dump_db miniflux-postgres miniflux miniflux /run/secrets/miniflux_db_password
dump_db sparkyfitness-db sparky sparkyfitness_db /run/secrets/sparky_fitness_db_password
