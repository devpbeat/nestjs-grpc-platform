#!/usr/bin/env bash
# Creates the key that encrypts workflow payloads in ENVIRONMENT (dev by default), once. It lives only
# in the cluster: losing it makes every payload encrypted with it unreadable.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

if ! "${kubectl[@]}" get secret payload-encryption >/dev/null 2>&1; then
  # 32 random bytes for AES-256. ENCRYPTION_KEY_ID says which ENCRYPTION_KEY_<id> encrypts new payloads.
  openssl rand -base64 32 | tr -d '\n' |
    "${kubectl[@]}" create secret generic payload-encryption \
      --from-literal=ENCRYPTION_KEY_ID=1 --from-file=ENCRYPTION_KEY_1=/dev/stdin >/dev/null
  echo "Created the payload encryption key in $environment"
fi
