#!/usr/bin/env bash
# Distribui as imagens do portfólio nos 7 projetos existentes:
#   7 capas (imagens 1..7) + 20 imagens de galeria (8..27, round-robin).
# Uso: bash fill-portfolio.sh /tmp/cgl-portfolio
set -uo pipefail
BASE=http://127.0.0.1:8055
DIR=${1:-/tmp/cgl-portfolio}
PROJECTS=(1 2 3 4 5 6 10)

set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')
AUTH="Authorization: Bearer $TOKEN"

# arquivo da imagem n (6 pode ser .jpg ou .jpeg)
img() {
  local n=$1
  for ext in jpeg jpg; do
    [ -f "$DIR/imagem_portifolio_$n.$ext" ] && { echo "$DIR/imagem_portifolio_$n.$ext"; return 0; }
  done
  return 1
}

IDS=()
for n in $(seq 1 27); do
  f=$(img "$n") || { echo "faltando imagem $n" >&2; exit 1; }
  ID=$(curl -s -X POST "$BASE/files" -H "$AUTH" -F "file=@$f" \
    | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("data",{}).get("id","") if "data" in d else "")')
  if [ -z "$ID" ]; then echo "falha no upload de $f" >&2; exit 1; fi
  INFO=""
  for i in $(seq 1 20); do
    INFO=$(curl -s "$BASE/files/$ID?fields=filesize,description,filename_download" -H "$AUTH")
    echo "$INFO" | grep -q '\[opt\]' && break
    sleep 3
  done
  echo "$n -> $ID  $INFO"
  IDS+=("$ID")
done

# capas: imagens 1..7 nos projetos 1,2,3,4,5,6,10
for i in "${!PROJECTS[@]}"; do
  PID=${PROJECTS[$i]}
  COVER=${IDS[$i]}
  BODY=$(python3 - "$PID" "$COVER" <<'PY'
import json, sys
print(json.dumps({"cover": sys.argv[2]}))
PY
)
  curl -s -X PATCH "$BASE/items/projects/$PID" -H "$AUTH" -H 'Content-Type: application/json' -d "$BODY" \
    | python3 -c "import sys,json; d=json.load(sys.stdin); print('projeto $PID capa:', (d.get('data') or d).get('cover'))"
done

# galerias: imagens 8..27 em round-robin, preservando a galeria atual
for i in "${!PROJECTS[@]}"; do
  PID=${PROJECTS[$i]}
  NEW=$(python3 - "$i" "${IDS[@]:7}" <<'PY'
import json, sys
i = int(sys.argv[1])
ids = sys.argv[2:]
print(json.dumps(ids[i::7]))
PY
)
  CUR=$(curl -s "$BASE/items/projects/$PID?fields=gallery" -H "$AUTH" \
    | python3 -c 'import sys,json; g=(json.load(sys.stdin).get("data") or {}).get("gallery") or []; print(json.dumps(g))')
  BODY=$(python3 - "$CUR" "$NEW" <<'PY'
import json, sys
cur = json.loads(sys.argv[1]); new = json.loads(sys.argv[2])
merged = list(dict.fromkeys(cur + new))
print(json.dumps({"gallery": merged}))
PY
)
  curl -s -X PATCH "$BASE/items/projects/$PID" -H "$AUTH" -H 'Content-Type: application/json' -d "$BODY" \
    | python3 -c "import sys,json; d=json.load(sys.stdin); g=(d.get('data') or d).get('gallery') or []; print('projeto $PID galeria:', len(g), 'imagens')"
done

echo "--- resumo do portfólio:"
curl -s "$BASE/items/projects?fields=id,title,cover,gallery&sort=id" -H "$AUTH" \
  | python3 -c 'import sys,json
for p in json.load(sys.stdin)["data"]:
    g = p.get("gallery") or []
    print(f"  #{p[\"id\"]} {p[\"title\"]}: capa={\"sim\" if p.get(\"cover\") else \"não\"}, galeria={len(g)}")'
