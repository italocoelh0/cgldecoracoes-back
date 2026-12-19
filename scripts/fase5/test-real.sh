#!/usr/bin/env bash
# Executa na VM (Fase 5): teste realista do pipeline com foto grande e PNG com alfa.
set -euo pipefail
cd /opt/cgl
mkdir -p /tmp/cgltest

python3 - <<'PY'
import json, urllib.request
env = dict(line.strip().split('=', 1) for line in open('/opt/cgl/.env') if '=' in line and not line.strip().startswith('#'))
req = urllib.request.Request('http://127.0.0.1:8055/auth/login', data=json.dumps({'email': env['ADMIN_EMAIL'], 'password': env['ADMIN_PASSWORD']}).encode(), headers={'Content-Type': 'application/json'})
open('/tmp/cgl-admin-token', 'w').write(json.load(urllib.request.urlopen(req))['data']['access_token'])
PY
TOKEN=$(cat /tmp/cgl-admin-token)

upload() {
  local file=$1 type=$2 title=$3
  curl -s -X POST http://127.0.0.1:8055/files \
    -H "Authorization: Bearer $TOKEN" \
    -F "file=@$file;type=$type" -F "title=$title" \
    | python3 -c 'import sys,json; d=json.load(sys.stdin)["data"]; print(d["id"], d["type"], d["filesize"], d.get("width"), d.get("height")); open("/tmp/cgltest/id","w").write(d["id"])'
}

wait_opt() {
  local id=$1
  for i in $(seq 1 30); do
    local meta
    meta=$(curl -s "http://127.0.0.1:8055/files/$id?fields=id,type,filesize,width,height,filename_download,description,metadata" -H "Authorization: Bearer $TOKEN")
    if echo "$meta" | python3 -c 'import sys,json; d=json.load(sys.stdin)["data"]; print("meta:", d["type"], d["filesize"], d.get("width"), d.get("height"), d["filename_download"], "desc=" + repr(d.get("description")), "exif_db=" + str(bool(d.get("metadata")))); sys.exit(0 if "[opt]" in (d.get("description") or "") else 1)'; then
      return 0
    fi
    sleep 3
  done
  echo "TIMEOUT aguardando $id"
  return 1
}

inspect() {
  local id=$1 out=$2
  curl -s -o "/tmp/cgltest/$out" "http://127.0.0.1:8055/assets/$id?download=1" -H "Authorization: Bearer $TOKEN"
  docker run --rm --user "$(id -u):$(id -g)" -v /tmp/cgltest:/data cgl-optimizer:latest node -e "
    require('sharp')('/data/$out').metadata().then(m => console.log('arquivo:', JSON.stringify({ format: m.format, width: m.width, height: m.height, exif: !!m.exif, hasAlpha: m.hasAlpha })));
  "
}

echo "--- foto realista 4000x3000 ---"
curl -sL --max-time 120 -o /tmp/cgltest/photo-raw.jpg https://picsum.photos/4000/3000
docker run --rm --user "$(id -u):$(id -g)" -v /tmp/cgltest:/out cgl-optimizer:latest node -e "
  const sharp = require('sharp');
  sharp('/out/photo-raw.jpg').withMetadata({ exif: { IFD0: { Make: 'CGLTest', Model: 'PhoneSim' } } }).jpeg({ quality: 92 }).toFile('/out/photo.jpg')
    .then(i => console.log('gerado', i.width + 'x' + i.height, i.size, 'bytes'));
"
upload /tmp/cgltest/photo.jpg image/jpeg "teste foto realista"
ID1=$(cat /tmp/cgltest/id)
wait_opt "$ID1"
inspect "$ID1" opt1.bin
curl -s -o /tmp/cgltest/t1.webp -w 'transform 800/webp: %{http_code} %{size_download} bytes %{content_type}\n' "http://127.0.0.1:8055/assets/$ID1?width=800&format=webp" -H "Authorization: Bearer $TOKEN"

echo "--- PNG com transparência 3000x2000 ---"
docker run --rm --user "$(id -u):$(id -g)" -v /tmp/cgltest:/out cgl-optimizer:latest node -e "
  const sharp = require('sharp');
  sharp({ create: { width: 3000, height: 2000, channels: 4, background: { r: 30, g: 120, b: 200, alpha: 0.5 } } })
    .png().toFile('/out/alpha.png').then(i => console.log('gerado', i.width + 'x' + i.height, i.size, 'bytes'));
"
upload /tmp/cgltest/alpha.png image/png "teste png alfa"
ID2=$(cat /tmp/cgltest/id)
wait_opt "$ID2"
inspect "$ID2" opt2.bin

echo "--- logs ---"
docker compose logs --since 15m optimizer | tail -30
