#!/usr/bin/env bash
# Sends every case of emails.json to both n8n webhooks and writes results/run-<time>.jsonl and EVALUATION.md.
#   ./evaluate.sh                 run all cases
#   ./evaluate.sh --report FILE   only rebuild EVALUATION.md from an earlier result file
# Needs: n8n with both workflows published (n8n/import.sh), the REST mock on port 8081, curl and jq.
# The Gemini free tier allows only a few requests per minute: PAUSE seconds between calls (default 10).
set -euo pipefail
cd "$(dirname "$0")"
N8N="${N8N_URL:-http://localhost:5678}"
PAUSE="${PAUSE:-10}"

if [ "${1:-}" = "--report" ]; then
  ./report.sh "$2"
  exit 0
fi

curl -sf "$N8N/healthz" >/dev/null || { echo "n8n is not reachable at $N8N" >&2; exit 1; }
curl -sf "http://localhost:8081/api/v1/orders/ORD-2026-119005" >/dev/null \
  || { echo "REST mock (port 8081, Sprint 5 version with customerEmail filter) is not reachable" >&2; exit 1; }

mkdir -p results
RUN="results/run-$(date +%Y%m%d-%H%M%S).jsonl"
: > "$RUN"

# POST a JSON body, retry once after 40 s on an error answer (rate limit); prints "<seconds>\t<json>"
call() {
  local path="$1" body="$2" out start end
  for attempt in 1 2; do
    start=$(date +%s)
    out=$(curl -s -m 150 -X POST "$N8N/webhook/$path" -H 'Content-Type: application/json' -d "$body" || true)
    end=$(date +%s)
    if echo "$out" | jq -e 'type == "object" and .error == null' >/dev/null 2>&1; then break; fi
    [ "$attempt" = 1 ] && sleep 40
  done
  echo "$out" | jq -e . >/dev/null 2>&1 || out='{"error":"no_json"}'
  printf '%s\t%s\n' "$((end - start))" "$(echo "$out" | jq -c .)"
}

total=$(jq length emails.json)
n=0
while read -r c; do
  n=$((n + 1))
  id=$(echo "$c" | jq -r .id)
  echo "[$n/$total] $id $(echo "$c" | jq -r .desc)"
  IFS=$'\t' read -r t_ext ext < <(call return-extract "$(echo "$c" | jq -c .input)")
  sleep "$PAUSE"
  IFS=$'\t' read -r t_ass ass < <(call return-assess "$(echo "$c" | jq -c '.assess + {returnId: ("TEST-" + .id), mailText: .input.emailBody}')")
  sleep "$PAUSE"
  jq -nc --argjson c "$c" --argjson e "$ext" --argjson a "$ass" --argjson te "$t_ext" --argjson ta "$t_ass" \
    '{id: $c.id, desc: $c.desc, group: $c.group, expect: $c.expect, extract: $e, assess: $a, secs: {extract: $te, assess: $ta}}' >> "$RUN"
done < <(jq -c '.[]' emails.json)

echo "Results: $RUN"
./report.sh "$RUN"
