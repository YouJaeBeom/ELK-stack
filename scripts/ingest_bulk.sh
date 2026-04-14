#!/usr/bin/env bash
#
# Elasticsearch _bulk API 를 사용하여 sample_logs.json 을 직접 적재합니다.
# Logstash 파이프라인 없이 빠르게 인덱싱할 때 사용하세요.
#
set -euo pipefail

ES_HOST="${ES_HOST:-http://localhost:9200}"
INDEX="${INDEX:-analytics-logs-direct}"
DATA_FILE="$(dirname "$0")/../data/sample_logs.json"

if [[ ! -f "$DATA_FILE" ]]; then
  echo "Data file not found: $DATA_FILE" >&2
  exit 1
fi

echo "[+] Target: ${ES_HOST}/${INDEX}"
echo "[+] Building bulk payload..."

BULK_PAYLOAD=$(mktemp)
trap 'rm -f "$BULK_PAYLOAD"' EXIT

while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  printf '{"index":{"_index":"%s"}}\n' "$INDEX" >> "$BULK_PAYLOAD"
  printf '%s\n' "$line" >> "$BULK_PAYLOAD"
done < "$DATA_FILE"

echo "[+] Sending bulk request..."
curl -s -H "Content-Type: application/x-ndjson" \
  -XPOST "${ES_HOST}/_bulk" \
  --data-binary "@${BULK_PAYLOAD}" | head -c 800
echo ""
echo "[+] Done. Refresh and count:"
curl -s -XPOST "${ES_HOST}/${INDEX}/_refresh" >/dev/null
curl -s "${ES_HOST}/${INDEX}/_count?pretty"
