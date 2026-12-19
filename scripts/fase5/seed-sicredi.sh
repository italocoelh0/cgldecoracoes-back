#!/usr/bin/env bash
# Sobe a foto da Sicredi pelo pipeline real e cria o projeto no portfólio.
set -uo pipefail
BASE=http://127.0.0.1:8055
IMG=/tmp/sicredi.jpeg

set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')

echo "--- categorias disponíveis:"
curl -s "$BASE/items/categories?fields=id,name&limit=50" -H "Authorization: Bearer $TOKEN" \
  | python3 -c 'import sys,json; d=json.load(sys.stdin); print([(i["id"], i["name"]) for i in d["data"]] if d.get("data") else d)' 2>/dev/null || true

echo "--- original: $(stat -c%s "$IMG") bytes"
RESP=$(curl -s -X POST "$BASE/files" -H "Authorization: Bearer $TOKEN" -F "file=@$IMG")
ID=$(echo "$RESP" | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["id"])')
echo "upload id: $ID"

for i in $(seq 1 20); do
  INFO=$(curl -s "$BASE/files/$ID?fields=filename_download,filesize,metadata,description,width,height,type" -H "Authorization: Bearer $TOKEN")
  echo "$INFO" | grep -q '"\[opt\]"' && break
  sleep 3
done
echo "--- após o optimizer: $INFO"

# Cria o projeto no portfólio com a foto como capa e na galeria.
CAT=$(curl -s "$BASE/items/categories?fields=id,name&limit=50" -H "Authorization: Bearer $TOKEN" \
  | python3 -c 'import sys,json
try:
    cats=json.load(sys.stdin)["data"]
except Exception:
    cats=[]
match=[c["id"] for c in cats if "lumin" in c["name"].lower() or "pintura" in c["name"].lower()]
print(match[0] if match else "")')
echo "--- categoria escolhida: ${CAT:-nenhuma}"

BODY=$(python3 - "$ID" "$CAT" <<'PY'
import json, sys
fid, cat = sys.argv[1], sys.argv[2]
item = {
    "title": "Fachada comercial",
    "slug": "fachada-comercial",
    "status": "published",
    "summary": "Iluminação de fachada comercial (foto de exemplo).",
    "cover": fid,
    "gallery": [fid],
}
if cat:
    item["category"] = cat
print(json.dumps(item))
PY
)
curl -s -X POST "$BASE/items/projects" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d "$BODY" | python3 -c 'import sys,json; d=json.load(sys.stdin); print("projeto criado:", d.get("data") or d)'
