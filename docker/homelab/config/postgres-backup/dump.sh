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

  # On host reboot, dockerd starts containers in parallel; wait briefly for Postgres.
  i=0
  while ! pg_isready -h "$host" -U "$user" -d "$db" -q; do
    i=$((i + 1))
    if [ "$i" -ge 15 ]; then
      echo "postgres-backup: timed out waiting for $host/$db" >&2
      return 1
    fi
    sleep 2
  done

  rm -f "$tmp"
  if ! PGPASSWORD="$(cat "$pass_file")" pg_dump -h "$host" -U "$user" -d "$db" --no-owner >"$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  mv "$tmp" "$out_dir/$db.sql"
}

rc=0
dump_db atuin-postgres "$ATUIN_DB_USERNAME" atuin /run/secrets/atuin_db_password || rc=1
dump_db miniflux-postgres miniflux miniflux /run/secrets/miniflux_db_password || rc=1
dump_db sparkyfitness-db sparky sparkyfitness_db /run/secrets/sparky_fitness_db_password || rc=1
exit "$rc"
