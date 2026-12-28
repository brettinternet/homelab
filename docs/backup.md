# Backup

## Cloudflare R2 Architecture

All remote backups use Cloudflare R2 **Standard** storage (not Infrequent Access: IA has no 10 GB free tier, charges $0.01/GB retrieval on nightly `restic check --read-data-subset=2%` and `prune` repacks, and bills a 30-day minimum on short-lived `locks/` and `index/` objects).

### API Token Hygiene

- Host tokens (`BACKUP_AWS_*` on `harambe`/`sienna` and `VAULTWARDEN_BACKUP_R2_*`) must be **`Object Read & Write`** scoped to their specific bucket only — **never** `Admin Read & Write`, so a compromised host cannot delete Bucket Lock rules.
- R2 has no object versioning and `Object Read & Write` includes delete, so immutability is enforced via R2 **Bucket Lock Rules**.

### Vaultwarden Bucket (`compose.auth.yaml`)

Each `.7z` archive is self-contained, so R2 manages both immutability and retention:

- **Bucket Lock Rule:** entire bucket (empty prefix), **30 days**.
- **Object Lifecycle Rule:** entire bucket (empty prefix), delete after **31 days** (R2 enforces the 30-day lock first, then expires archives).
- `vaultwarden-backup` sets `BACKUP_KEEP_DAYS: 0` so it never attempts deletes against locked objects.

### Restic Buckets (`harambe` & `sienna`)

- **No object-expiration lifecycle rules** (keep only R2's default 7-day abort-incomplete-multipart rule) — time-expiring deduplicated pack files corrupts newer snapshots.
- **`locks/` is intentionally unlocked** so hosts can clear their own lock files after each backup.
- **Bucket Lock Rules** (configured per bucket in R2 → Settings):

| Prefix | Retention | Purpose |
| --- | --- | --- |
| `config` | Indefinite | Protects repo header |
| `keys/` | Indefinite | Protects encryption keys |
| `snapshots/` | 14 days | Matches `--keep-within 14d` |
| `data/` | 7 days | Protects recent pack files without colliding with weekly `prune` repacks |
| `index/` | 7 days | Protects recent pack indexes |

### Off-Host Pruning (Noon)

- `restic-remote-backup` on `harambe` and `sienna` mounts all `/data/*` volumes `:ro` (SQLite snapshots are written by a separate `network_mode: none` `sqlite-backup` container) and omits `RESTIC_FORGET_ARGS`.
- `restic-remote-prune` is disabled from the default `backup` profile (moved to `profiles: [prune]`).
- Weekly pruning runs off-host from macOS via `noon.yaml` (`every monday at 9am` → `task backup:prune` → `scripts/restic-prune.sh`), using time-based retention (`--keep-within 14d --keep-within-daily 14d --keep-within-weekly 1m --keep-within-monthly 1y`) and pinging each stack's Healthchecks prune UUID (`/start`, success, `/fail`).
- Preview safely without touching data or Healthchecks: `task backup:prune:homelab -- --dry-run`.

### Debugging Notes

- **HTTP `409 ObjectLockedByBucketPolicy` during `restic forget --prune`:** A retention window tried to delete or repack an object still inside its R2 Bucket Lock window. Ensure `--keep-within` stays ≥ the `snapshots/` lock (14d) and strictly greater than the `data/` and `index/` locks (7d).
- **HTTP `409` during `restic backup` on `locks/`:** A Bucket Lock rule was accidentally applied to the whole bucket or `locks/`. Remove any lock covering `locks/`.
- **R2 limitation:** Bucket Lock timers count from each object's upload date (and R2 lacks versioning), so unchanged pack files in `data/` older than 7 days are unlocked. If full-history immutability is ever required for Restic, migrate Restic buckets to Backblaze B2 (versioned buckets + keys without `deleteFiles`).

---

## Manual / Host Reference

See [backup programs](https://wiki.archlinux.org/index.php/List_of_applications/Security#Backup_programs)

### Clone drive

1. Download [Clonezilla ISO](https://clonezilla.org/downloads/download.php?branch=stable)
1. Copy image ISO to USB drive
   1. Find USB drive name with `lsblk`
   1. Run: `sudo dd bs=4M if=~/Downloads/clonezilla-live-2.7.0-10-amd64.iso of=/dev/sdb conv=fdatasync` ([example](https://www.howtogeek.com/414574/how-to-burn-an-iso-file-to-a-usb-drive-in-linux/))
1. Boot from USB
1. [Follow Clonezilla guide](https://clonezilla.org/show-live-doc-content.php?topic=clonezilla-live/doc/03_Disk_to_disk_clone)

### /etc

Setup [etckeeper](https://wiki.archlinux.org/index.php/Etckeeper) and use HTTP remote with GitHub Personal Access Token for password.
