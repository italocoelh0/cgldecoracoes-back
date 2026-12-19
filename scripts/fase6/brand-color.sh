#!/usr/bin/env bash
# Atualiza a cor da marca no painel do Directus para o azul da nova identidade.
set -uo pipefail
BASE=http://127.0.0.1:8055
set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')
AUTH="Authorization: Bearer $TOKEN"
echo "antes: $(curl -s "$BASE/settings?fields=project_color" -H "$AUTH")"
curl -s -X PATCH "$BASE/settings" -H "$AUTH" -H 'Content-Type: application/json' \
  -d '{"project_color":"#0E5E8C"}' >/dev/null
echo "depois: $(curl -s "$BASE/settings?fields=project_color" -H "$AUTH")"
