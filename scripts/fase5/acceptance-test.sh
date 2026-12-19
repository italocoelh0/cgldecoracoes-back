#!/usr/bin/env bash
# Teste de aceite: imagem grande (~6 MB) -> deve chegar ao R2 com <= 300 KB, sem EXIF.
set -uo pipefail
BASE=http://127.0.0.1:8055

docker exec cgl-optimizer-1 node -e '
const sharp = require("sharp");
const crypto = require("crypto");
const w = 4000, h = 3000;
const buf = crypto.randomBytes(w * h * 3);
sharp(buf, { raw: { width: w, height: h, channels: 3 } })
  .jpeg({ quality: 80 })
  .withMetadata({ exif: { IFD0: { Make: "CGLTest", Model: "PhoneSim" } } })
  .toFile("/tmp/big.jpg")
  .then(i => console.log("gerada:", i.width + "x" + i.height, i.size, "bytes"));
' || exit 1
docker cp cgl-optimizer-1:/tmp/big.jpg /tmp/big.jpg
ls -l /tmp/big.jpg

set -a; . /opt/cgl/.env; set +a
TOKEN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["access_token"])')

ID=$(curl -s -X POST "$BASE/files" -H "Authorization: Bearer $TOKEN" -F "file=@/tmp/big.jpg" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["data"]["id"])')
echo "upload id: $ID"

for i in $(seq 1 20); do
  INFO=$(curl -s "$BASE/files/$ID?fields=filesize,metadata,description,filename_download,width,height" -H "Authorization: Bearer $TOKEN")
  echo "$INFO" | grep -q '"\[opt\]"' && break
  sleep 3
done
echo "final: $INFO"

echo "--- no bucket:"
rclone lsf r2:cgl-media | grep "$ID" || echo "objeto não encontrado"
echo "--- download:"
curl -s -o /dev/null -w 'asset: %{http_code} %{size_download} bytes\n' "$BASE/assets/$ID" -H "Authorization: Bearer $TOKEN"

curl -s -o /dev/null -w 'delete teste: %{http_code}\n' -X DELETE "$BASE/files/$ID" -H "Authorization: Bearer $TOKEN"
rm -f /tmp/big.jpg
docker exec cgl-optimizer-1 rm -f /tmp/big.jpg
echo "limpo"
