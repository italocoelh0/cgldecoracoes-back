#!/usr/bin/env bash
set -uo pipefail
docker exec cgl-postgres-1 psql -U cgl -d cgl -c "select id, filename_disk, storage, filesize from directus_files order by uploaded_on"
echo "--- bucket:"
rclone lsf r2:cgl-media
echo "--- erros recentes do directus:"
cd /opt/cgl && docker compose logs --tail=80 directus | grep -iE "error|exception|ENOENT" | tail -6
