#!/usr/bin/env bash
# Re-encrypt every tracked SOPS file to the recipients in .sops.yaml.
#
# 1. Decrypt every file with the current identities and hash the plaintext.
# 2. updatekeys (set exact recipients from .sops.yaml, dropping any others),
#    then rotate (fresh data key wrapped only for the current recipients).
# 3. Verify each file lists exactly those recipients and decrypts to
#    identical plaintext.
#
# Edit the recipient list in .sops.yaml first. Nothing is committed. On
# failure, restore with:
#   git checkout -- <sops files>
set -euo pipefail

root_dir="$(git rev-parse --show-toplevel)"
config_file="$root_dir/.sops.yaml"
recipient_re='age1[0-9a-z]{50,}'

cd "$root_dir"

die() {
  echo "error: $*" >&2
  exit 1
}

for cmd in sops git shasum; do
  command -v "$cmd" >/dev/null || die "missing $cmd"
done

files=()
while IFS= read -r f; do
  files+=("$f")
done < <(git ls-files -- '*.sops.yaml' '*.sops.yml' '*sops.env' | grep -v '^\.sops\.yaml$')
[ "${#files[@]}" -gt 0 ] || die "no SOPS files found"

git diff --quiet HEAD -- "${files[@]}" ||
  die "uncommitted changes in SOPS files; commit or stash first"

want="$(grep -oE "$recipient_re" "$config_file" | sort -u)"
[ -n "$want" ] || die "no age recipients in .sops.yaml"

sample_tagpq="$(grep -m1 '^age1tagpq1' <<< "$want" || true)"
if [ -n "$sample_tagpq" ]; then
  printf 'k: v\n' | sops --config /dev/null --encrypt --age "$sample_tagpq" --input-type yaml --output-type yaml /dev/stdin >/dev/null 2>&1 ||
    die "installed sops does not support age1tagpq1 recipients yet; upgrade sops first"
fi

classical="$(grep -Ev '^age1(pq|tagpq)1' <<< "$want" || true)"
if [ -n "$classical" ]; then
  echo "WARNING: classical (non-PQ) recipients in .sops.yaml — ciphertexts remain classically breakable:" >&2
  printf '  %s\n' "$classical" >&2
fi

before=()
for f in "${files[@]}"; do
  grep -q 'ENC\[AES256_GCM' "$f" || die "$f is not encrypted"
  echo "Decrypting $f"
  before+=("$(sops decrypt "$f" | shasum -a 256)") || die "cannot decrypt $f"
done

echo
echo "Recipients:"
printf '  %s\n' "$want"
echo "Files:"
printf '  %s\n' "${files[@]}"
read -rp "Rekey? [y/N] " answer
[ "$answer" = y ] || [ "$answer" = Y ] || die "aborted"

for f in "${files[@]}"; do
  echo "Re-encrypting $f"
  sops updatekeys --yes "$f"
  sops rotate --in-place "$f"
done

for i in "${!files[@]}"; do
  f="${files[$i]}"
  have="$(grep -oE "$recipient_re" "$f" | sort -u)"
  [ "$have" = "$want" ] || die "$f recipients do not match .sops.yaml"
  echo "Verifying $f"
  after="$(sops decrypt "$f" | shasum -a 256)"
  [ "$after" = "${before[$i]}" ] || die "$f plaintext changed after rekey"
done

cat <<EOF

Rekey complete. All ${#files[@]} files verified.

Old ciphertext in git history still opens with any removed key; rotate the
secret values themselves if a removed key may have leaked.
EOF
