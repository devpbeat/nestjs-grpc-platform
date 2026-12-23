#!/usr/bin/env bash
# Opens the Temporal Web UI and the codec server it uses to decrypt payloads in the browser.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/environment.sh

children=()
trap 'kill "${children[@]}" 2>/dev/null; exit 0' INT TERM
./scripts/forward.sh temporal temporal-web 8233:8080 &
children+=("$!")
# The UI calls http://localhost:8888 from the browser. Without it, payloads stay encrypted.
./scripts/forward.sh "$environment" referral-worker 8888:8080 &
children+=("$!")
echo "Temporal Web UI: http://localhost:8233, payloads decrypted through http://localhost:8888"
echo "Press Ctrl+C to stop"
wait
