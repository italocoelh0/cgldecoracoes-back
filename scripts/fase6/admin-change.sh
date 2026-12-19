#!/usr/bin/env bash
# Troca o hero_subtitle do singleton settings para testar a reflexão no site.
# Uso: bash admin-change.sh "novo texto"   (imprime o valor antigo para restaurar)
set -uo pipefail
BASE=http://127.0.0.1:8055
NEW=${1:?informe o novo texto}
set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')
AUTH="Authorization: Bearer $TOKEN"
OLD=$(curl -s "$BASE/items/settings?fields=hero_subtitle" -H "$AUTH" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["hero_subtitle"])')
BODY=$(python3 -c 'import json,sys; print(json.dumps({"hero_subtitle": sys.argv[1]}))' "$NEW")
curl -s -X PATCH "$BASE/items/settings" -H "$AUTH" -H 'Content-Type: application/json' -d "$BODY" >/dev/null
echo "antigo: $OLD"
echo "novo:   $NEW"
