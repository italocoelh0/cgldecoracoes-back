#!/usr/bin/env bash
# Validação final do storage R2 + limpeza dos artefatos de teste.
set -uo pipefail
BASE=http://127.0.0.1:8055
set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')

ID=${CGL_TEST_FILE_ID:?defina CGL_TEST_FILE_ID}
LEGACY_ID=${CGL_LEGACY_FILE_ID:?defina CGL_LEGACY_FILE_ID}
echo "--- info do upload otimizado:"
curl -s "$BASE/files/$ID?fields=filename_download,filesize,metadata,description,storage" -H "Authorization: Bearer $TOKEN"; echo
echo "--- download e transformação:"
curl -s -o /dev/null -w 'asset: %{http_code} %{size_download} bytes\n' "$BASE/assets/$ID" -H "Authorization: Bearer $TOKEN"
curl -s -o /dev/null -w 'transform webp 800: %{http_code} %{size_download} bytes\n' "$BASE/assets/$ID?width=800&format=webp" -H "Authorization: Bearer $TOKEN"
echo "--- objeto no bucket:"
rclone lsf r2:cgl-media | grep "$ID"
echo "--- arquivo antigo migrado ainda servido:"
curl -s -o /dev/null -w 'logo antigo: %{http_code} %{size_download} bytes\n' "$BASE/assets/$LEGACY_ID" -H "Authorization: Bearer $TOKEN"
echo "--- uso do bucket (entrada do alarme do janitor):"
rclone size r2:cgl-media
echo "--- limpeza:"
curl -s -o /dev/null -w 'delete teste: %{http_code}\n' -X DELETE "$BASE/files/$ID" -H "Authorization: Bearer $TOKEN"
rm -rf /tmp/cgltest /tmp/last-upload-id /tmp/test-upload-id /tmp/uploads-migrate /home/ubuntu/tmp-r2
echo "limpo"
