#!/usr/bin/env bash
# Executa na VM (Fase 5): publica os arquivos do optimizer e obtém um token admin local.
# Uso: scp ... e depois `bash /tmp/phase5-setup.sh`.
set -euo pipefail
cd /opt/cgl

cp docker-compose.yml "docker-compose.yml.bak-$(date +%F)"
cp /tmp/docker-compose.yml .
mkdir -p optimizer
cp /tmp/optimizer/Dockerfile /tmp/optimizer/index.js /tmp/optimizer/package.json /tmp/optimizer/package-lock.json optimizer/
docker compose config >/dev/null
echo "compose ok"

get_env() { grep -m1 "^$1=" .env | cut -d= -f2-; }
ADMIN_EMAIL=$(get_env ADMIN_EMAIL)
ADMIN_PASSWORD=$(get_env ADMIN_PASSWORD)
TOKEN=$(curl -fsS -X POST http://127.0.0.1:8055/auth/login \
  -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["access_token"])')
printf '%s' "$TOKEN" > /tmp/cgl-admin-token
chmod 600 /tmp/cgl-admin-token
echo "admin token ok"

grep -o '^[A-Z_]*=' .env | tr '\n' ' '
echo
