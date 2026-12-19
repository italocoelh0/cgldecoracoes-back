#!/usr/bin/env bash
# Libera as origens locais de teste no CORS do Directus e recria o serviço.
set -euo pipefail
cd /opt/cgl
cp .env .env.bak-$(date +%Y%m%d-%H%M%S)
if grep -q '^CORS_ORIGIN=' .env; then
  sed -i 's#^CORS_ORIGIN=.*#CORS_ORIGIN=https://cgldecoracoes.com.br,http://localhost:8000,http://127.0.0.1:8000#' .env
else
  echo 'CORS_ORIGIN=https://cgldecoracoes.com.br,http://localhost:8000,http://127.0.0.1:8000' >> .env
fi
grep '^CORS_ORIGIN=' .env
docker compose up -d directus >/dev/null
for i in $(seq 1 30); do
  code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8055/server/health || true)
  [ "$code" = "200" ] && break
  sleep 2
done
echo "health: $code"
curl -s -D - -o /dev/null -H "Origin: http://localhost:8000" http://127.0.0.1:8055/items/settings | grep -i 'access-control-allow-origin' || echo "sem header CORS"
