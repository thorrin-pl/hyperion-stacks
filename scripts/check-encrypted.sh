#!/usr/bin/env bash
set -euo pipefail

errors=0

for file in "$@"; do
  [ -f "$file" ] || continue

  # Pliki SOPS (*.sops.*, np. *.sops.yaml, *.sops.env, *.sops.secret oraz secrets.env)
  if [[ "$file" =~ ([^/]\.sops(\.|$)|(^|/)secrets\.env$) ]]; then
    if ! grep -q 'ENC\[AES256_GCM,' "$file"; then
      echo "BŁĄD: $file nie jest zaszyfrowany przez SOPS!"
      errors=1
    fi
  fi
done

exit "$errors"