#!/usr/bin/env bash
# Janitor de mídia do CGL: reaplica a otimização em arquivos legados e vigia o uso do R2.
# Roda na VM (cron semanal). Saída 2 quando o uso do R2 passa de 70%.
set -euo pipefail
ENV_FILE=${ENV_FILE:-/opt/cgl/.env}
R2_LIMIT_BYTES=${R2_LIMIT_BYTES:-10737418240}   # 10 GiB do plano free
R2_ALERT_PCT=${R2_ALERT_PCT:-70}

get_env() { grep -m1 "^$1=" "$ENV_FILE" | cut -d= -f2- || true; }
DIRECTUS_URL=${DIRECTUS_URL:-http://127.0.0.1:8055}
OPTIMIZER_URL=${OPTIMIZER_URL:-http://127.0.0.1:3000}
TOKEN=$(get_env OPTIMIZER_TOKEN)
ALARM_WEBHOOK_URL=${ALARM_WEBHOOK_URL:-$(get_env ALARM_WEBHOOK_URL)}

if [ -z "$TOKEN" ]; then
  echo "OPTIMIZER_TOKEN ausente em $ENV_FILE" >&2
  exit 1
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "[$(date -Is)] janitor iniciado"
curl -fsS "$DIRECTUS_URL/files?limit=1000&sort=uploaded_on&fields=id,filename_download,type,filesize,description" \
  -H "Authorization: Bearer $TOKEN" > "$WORK/files.json"

python3 - "$WORK/files.json" > "$WORK/legacy.txt" <<'PY'
import json, sys
allowed = {'image/jpeg', 'image/png', 'image/webp', 'image/avif', 'image/heic', 'image/heif'}
data = json.load(open(sys.argv[1]))['data']
for f in data:
    if (f.get('type') or '').lower() in allowed and '[opt]' not in (f.get('description') or ''):
        print(f['id'])
PY

count=$(wc -l < "$WORK/legacy.txt" | tr -d ' ')
echo "arquivos legados para otimizar: $count"
while read -r id; do
  [ -z "$id" ] && continue
  curl -fsS -X POST "$OPTIMIZER_URL/optimize" \
    -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
    -d "{\"file_id\":\"$id\"}"
  echo
done < "$WORK/legacy.txt"

if command -v rclone >/dev/null 2>&1 && rclone listremotes 2>/dev/null | grep -q '^r2:'; then
  used=$(rclone size r2:cgl-media --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["bytes"])')
  pct=$(( used * 100 / R2_LIMIT_BYTES ))
  echo "uso R2: $used bytes (${pct}% de ${R2_LIMIT_BYTES})"
  if [ "$pct" -ge "$R2_ALERT_PCT" ]; then
    msg="R2 do CGL em ${pct}% (${used} bytes). Limpe mídia ou aumente o plano."
    echo "ALARME: $msg" >&2
    if [ -n "$ALARM_WEBHOOK_URL" ]; then
      curl -fsS -X POST "$ALARM_WEBHOOK_URL" -H 'Content-Type: application/json' \
        -d "{\"text\":\"$msg\"}" >/dev/null || echo "falha ao enviar o alarme" >&2
    fi
    exit 2
  fi
else
  echo "rclone sem remote 'r2': uso do R2 não verificado"
fi

echo "[$(date -Is)] janitor concluído"
