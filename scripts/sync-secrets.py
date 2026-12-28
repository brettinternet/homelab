#!/usr/bin/env python3
"""Stream secret env vars as an in-memory tar archive (mode 0444, no trailing newline) to stdout."""

import io
import os
import sys
import tarfile

names = sys.argv[1:]
if not names:
    sys.exit("Usage: sync-secrets.py VAR_NAME [VAR_NAME ...]")

missing = [n for n in names if not os.environ.get(n)]
if missing:
    sys.exit(f"Missing required secret env var(s): {', '.join(missing)}")

with tarfile.open(fileobj=sys.stdout.buffer, mode="w|") as tar:
    for name in names:
        data = os.environ[name].encode("utf-8")
        info = tarfile.TarInfo(name=name)
        info.size = len(data)
        info.mode = 0o444
        tar.addfile(info, io.BytesIO(data))
