#!/usr/bin/env bash
set -euo pipefail

if [[ $# -eq 0 ]]; then
  exit 0
fi

# Prettier rejects explicit symlink paths (e.g. .pi/mcp.json) and deleted files.
files=()
for f in "$@"; do
  if [[ -f "$f" && ! -L "$f" ]]; then
    files+=("$f")
  fi
done

if [[ ${#files[@]} -eq 0 ]]; then
  exit 0
fi

exec mise exec prettier -- prettier --check --ignore-unknown -- "${files[@]}"
