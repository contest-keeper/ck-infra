#!/usr/bin/env bash
# contest-scaler.sh must change the Hub's size only on a clear answer that differs from the live size, and must leave
# it alone on any error. curl and az are replaced by small fakes. Run from the repository root.
set -uo pipefail
script="$PWD/infra/azure/scripts/contest-scaler.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/curl" <<'FAKE'
#!/usr/bin/env bash
cat > /dev/null
while [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done
printf '%s' "$MOCK_BODY" > "$out"
printf '%s' "$MOCK_CODE"
exit "${MOCK_CURL_RC:-0}"
FAKE
cat > "$tmp/bin/az" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$LOG"
[ "$1 $2" = "containerapp show" ] && echo "$MOCK_HAVE"
exit 0
FAKE
chmod +x "$tmp/bin/curl" "$tmp/bin/az"

failed=0
# run <name> <body> <code> <curl rc> <live size> <expected updates>
run() {
  local name=$1 expected=$6 updates
  export LOG="$tmp/log" MOCK_BODY=$2 MOCK_CODE=$3 MOCK_CURL_RC=$4 MOCK_HAVE=$5
  : > "$LOG"
  PATH="$tmp/bin:$PATH" CK_CONTEST_MODE_TOKEN=t HUB_FQDN=hub LEAD_MINUTES=30 GRACE_MINUTES=15 AZURE_CLIENT_ID=c \
    RESOURCE_GROUP=g HUB_APP=a UP_CPU=1 UP_MEMORY=2Gi UP_MIN_REPLICAS=1 DOWN_CPU=0.25 DOWN_MEMORY=0.5Gi DOWN_MIN_REPLICAS=0 \
    bash "$script" > /dev/null 2>&1
  updates=$(grep -c "^containerapp update" "$LOG")
  if [ "$updates" != "$expected" ]; then echo "FAIL: $name: $updates updates, expected $expected"; failed=1; fi
}
run "malformed body" '{"nope":1}' 200 0 "0.25 0.5Gi 0" 0
run "not 200" '{"up":true}' 500 0 "0.25 0.5Gi 0" 0
run "503 unknown window" '' 503 0 "1.0 2Gi 1" 0
run "curl fails" '' 000 7 "1.0 2Gi 1" 0
run "up and already up" '{"up":true,"until":null,"next_start":null}' 200 0 "1.0 2.0Gi 1" 0
run "down and already down" '{"up":false,"until":null,"next_start":null}' 200 0 "0.25 0.5Gi 0" 0
run "up from down" '{"up":true,"until":null,"next_start":null}' 200 0 "0.25 0.5Gi 0" 1
run "down from up" '{"up":false,"until":null,"next_start":null}' 200 0 "1.0 2Gi 1" 1
[ "$failed" = 0 ] && echo "contest-scaler: ok"
exit "$failed"
