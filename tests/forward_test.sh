#!/usr/bin/env bash
# Checks that a port-forward is opened again when it drops, and that stopping it leaves nothing running.
# kubectl is replaced, so it needs no cluster.
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d)"
mkdir "$work/bin"
forward=""
trap '[ -z "$forward" ] || kill "$forward" 2>/dev/null || true; rm -rf "$work"' EXIT
fail() { echo "FAIL $1" >&2; exit 1; }
# Each fake port-forward writes one line and "drops" after half a second.
cat >"$work/bin/kubectl" <<'SH'
#!/usr/bin/env bash
echo "$$" >>"$STARTS"
exec sleep 0.5
SH
chmod +x "$work/bin/kubectl"
export STARTS="$work/starts" FORWARD_RETRY_DELAY=0.1

PATH="$work/bin:$PATH" ./scripts/forward.sh monitoring monitoring-grafana 19999:80 >"$work/output" 2>&1 &
forward=$!
sleep 2
[ "$(wc -l <"$work/starts")" -ge 3 ] || fail "the port-forward was not opened again: $(cat "$work/output")"
echo "ok   a port-forward that drops is opened again"

kill "$forward"
wait "$forward" 2>/dev/null || true
sleep 0.7
while read -r pid; do
  if kill -0 "$pid" 2>/dev/null; then fail "kubectl $pid is still running after stopping"; fi
done <"$work/starts"
echo "ok   stopping it stops kubectl too"

nc -l 127.0.0.1 19998 >/dev/null 2>&1 &
listener=$!
sleep 0.3
if PATH="$work/bin:$PATH" ./scripts/forward.sh monitoring monitoring-grafana 19998:80 >"$work/output" 2>&1; then
  kill "$listener"; fail "a port that is in use was accepted"
fi
kill "$listener" 2>/dev/null || true
grep -q "19998 is in use" "$work/output" || fail "unexpected message: $(cat "$work/output")"
echo "ok   rejected: a port that is in use"
