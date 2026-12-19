#!/usr/bin/env bash
# Instala (sem duplicar) o cron semanal do janitor de mídia.
set -euo pipefail
LINE='0 4 * * 0 /opt/cgl/scripts/media-janitor.sh >> /home/ubuntu/cgl-media-janitor.log 2>&1'
( crontab -l 2>/dev/null | grep -vF 'media-janitor.sh' || true; echo "$LINE" ) | crontab -
echo "crontab:"
crontab -l
