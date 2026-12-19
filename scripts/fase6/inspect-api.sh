#!/usr/bin/env bash
# Inspeciona coleções, permissões públicas e dados dos singletons para a Fase 6.
set -uo pipefail
BASE=http://127.0.0.1:8055
set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')

echo "=== coleções ==="
curl -s "$BASE/collections?fields=collection,meta.singleton" -H "Authorization: Bearer $TOKEN" \
  | python3 -c 'import sys,json
for c in json.load(sys.stdin)["data"]:
    m = c.get("meta") or {}
    print(c["collection"], "(singleton)" if m.get("singleton") else "")'

echo
echo "=== campos de settings / site_seo / projects ==="
for c in settings site_seo projects; do
  echo "--- $c"
  curl -s "$BASE/fields/$c" -H "Authorization: Bearer $TOKEN" \
    | python3 -c 'import sys,json
for f in json.load(sys.stdin)["data"]:
    print(" ", f["field"], "|", f["type"], "|", (f.get("meta") or {}).get("interface") or "")'
done

echo
echo "=== dados ==="
for c in settings site_seo; do
  echo "--- $c"
  curl -s "$BASE/items/$c" -H "Authorization: Bearer $TOKEN"; echo
done
curl -s "$BASE/items/projects?limit=3&fields=id,title,slug,status,cover,gallery,category&sort=id" -H "Authorization: Bearer $TOKEN"; echo

echo
echo "=== permissões do role public ==="
curl -s "$BASE/permissions?filter%5Brole%5D%5B_name%5D%5D=Public&limit=100&fields=collection,action,fields,permissions,validation" -H "Authorization: Bearer $TOKEN" \
  | python3 -m json.tool
