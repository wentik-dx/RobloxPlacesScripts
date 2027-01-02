#!/usr/bin/env bash
# Runs the headless Dermo client test against a fresh offline server.py.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="/data/data/com.termux/files/usr/tmp/opencode/dermo_client_test"
PORT="${DERMO_TEST_PORT:-19876}"

rm -rf "$TMP"
mkdir -p "$TMP"
cd "$ROOT"

DERMO_OFFLINE=1 python3 "$ROOT/server.py" --host 127.0.0.1 --port "$PORT" --db "$TMP/test.db" >"$TMP/server.log" 2>&1 &
SERVER_PID=$!
cleanup() {
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
}
trap cleanup EXIT

ready=0
for _ in $(seq 1 50); do
    if python3 - "$PORT" <<'PY'
import sys, urllib.request
try:
    with urllib.request.urlopen("http://127.0.0.1:%s/health" % sys.argv[1], timeout=0.3) as r:
        sys.exit(0 if r.status == 200 else 1)
except Exception:
    sys.exit(1)
PY
    then
        ready=1
        break
    fi
    sleep 0.1
done
if [ "$ready" != "1" ]; then
    echo "server.py did not start" >&2
    cat "$TMP/server.log" >&2
    exit 1
fi

DERMO_MOCK_HTTP_DIR="$TMP/http" lua tests/test_client.lua "http://127.0.0.1:$PORT" 1001 Alice 1002 Bob
