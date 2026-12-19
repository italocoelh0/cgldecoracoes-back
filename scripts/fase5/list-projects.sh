#!/usr/bin/env bash
# Lista os projetos do portfólio para decidir onde vincular a foto.
set -uo pipefail
BASE=http://127.0.0.1:8055
set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')
curl -s "$BASE/items/projects?fields=id,title,slug,status,cover,gallery&limit=50" -H "Authorization: Bearer $TOKEN" \
  | python3 -m json.tool
