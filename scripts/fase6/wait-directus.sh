#!/usr/bin/env bash
# Espera o Directus voltar e confere o CORS local.
for i in $(seq 1 60); do
  code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8055/server/health)
  [ "$code" = "200" ] && break
  sleep 3
done
echo "health=$code"
docker ps --format '{{.Names}} {{.Status}}' | grep directus
curl -s -D - -o /dev/null -H 'Origin: http://localhost:8000' http://127.0.0.1:8055/items/settings | grep -i 'access-control-allow-origin' || echo 'sem header CORS'
