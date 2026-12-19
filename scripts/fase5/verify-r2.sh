#!/usr/bin/env bash
# Espera o Directus ficar saudável e testa upload real no storage R2.
set -uo pipefail
BASE=http://127.0.0.1:8055
code=000
for i in $(seq 1 24); do
  code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/server/health")
  [ "$code" = 200 ] && break
  sleep 5
done
echo "health=$code"
docker ps --format '{{.Names}}: {{.Status}}' | grep directus
[ "$code" = 200 ] || exit 1

cd /opt/cgl
set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')
echo "login ok: ${TOKEN:+sim}"

ls -l /tmp/cgltest/ 2>/dev/null | head -5 || true
TESTIMG=/tmp/cgltest/photo.jpg
[ -f "$TESTIMG" ] || { echo "sem imagem de teste em $TESTIMG"; exit 2; }

RESP=$(curl -s -X POST "$BASE/files" -H "Authorization: Bearer $TOKEN" -F "file=@$TESTIMG")
echo "$RESP" | python3 -c '
import sys, json
d = json.load(sys.stdin)["data"]
print("upload:", d["id"], d["filename_download"], d["filesize"], d.get("storage"))
open("/tmp/last-upload-id", "w").write(d["id"])
'
ID=$(cat /tmp/last-upload-id)
sleep 6
echo "--- via API (após optimizer):"
curl -s "$BASE/files/$ID?fields=filename_download,filesize,metadata" -H "Authorization: Bearer $TOKEN" | head -c 400; echo
echo "--- no bucket R2:"
rclone lsf r2:cgl-media | grep "$ID" || rclone lsf r2:cgl-media | tail -5
echo "--- download do asset:"
curl -s -o /dev/null -w 'asset: %{http_code} %{size_download} bytes\n' "$BASE/assets/$ID" -H "Authorization: Bearer $TOKEN"
curl -s -o /dev/null -w 'transform webp 800: %{http_code} %{size_download} bytes\n' "$BASE/assets/$ID?width=800&format=webp" -H "Authorization: Bearer $TOKEN"
echo "$ID" > /tmp/test-upload-id
