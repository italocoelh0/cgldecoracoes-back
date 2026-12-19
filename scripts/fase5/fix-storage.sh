#!/usr/bin/env bash
set -uo pipefail
LEGACY_ID=${CGL_LEGACY_FILE_ID:?defina CGL_LEGACY_FILE_ID}
docker exec cgl-postgres-1 psql -U cgl -d cgl -c "update directus_files set storage='r2' where storage='local'"
curl -s -o /dev/null -w 'logo antigo: %{http_code} %{size_download} bytes\n' http://127.0.0.1:8055/assets/"$LEGACY_ID"
