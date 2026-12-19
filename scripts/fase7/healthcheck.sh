#!/usr/bin/env bash
# Vigia da VM do CGL (cron a cada 5 min):
#   - Directus /server/health, cloudflared, disco, memória e backup
#     (idade do dump local + estado da última execução do backup);
#   - grava falhas em /home/ubuntu/cgl-health.log;
#   - envia alarme para ALARM_WEBHOOK_URL (no máximo 1 por hora).
# UptimeRobot cobre o que esta checagem não consegue ver: a VM inteira fora do ar.
set -uo pipefail

ENV_FILE=${ENV_FILE:-/opt/cgl/.env}
BACKUP_DIR=${BACKUP_DIR:-/opt/cgl/backups}
HEALTH_URL=${HEALTH_URL:-http://127.0.0.1:8055/server/health}
STATE_FILE=${STATE_FILE:-/opt/cgl/.health-alarm}
DISK_ALERT_PCT=${DISK_ALERT_PCT:-80}
MEM_ALERT_KB=${MEM_ALERT_KB:-60000}      # ~60 MB disponíveis
BACKUP_MAX_AGE_H=${BACKUP_MAX_AGE_H:-48}

get_env() { grep -m1 "^$1=" "$ENV_FILE" | cut -d= -f2- || true; }
ALARM_WEBHOOK_URL=${ALARM_WEBHOOK_URL:-$(get_env ALARM_WEBHOOK_URL)}

alarm() {
  local msg=$1 now last
  now=$(date +%s)
  last=$(cat "$STATE_FILE" 2>/dev/null || echo 0)
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  echo "[$(date -Is)] FAIL: $msg"
  if [ $((now - last)) -ge 3600 ]; then
    if [ -n "${ALARM_WEBHOOK_URL:-}" ]; then
      curl -fsS -X POST "$ALARM_WEBHOOK_URL" -H 'Content-Type: application/json' \
        -d "{\"text\":\"CGL na VM: $msg\"}" >/dev/null 2>&1 || echo "falha ao enviar o alarme"
    fi
    echo "$now" > "$STATE_FILE"
  fi
}

curl -fsS --max-time 10 "$HEALTH_URL" >/dev/null || alarm "Directus /server/health não respondeu"

docker inspect -f '{{.State.Running}}' cgl-cloudflared-1 2>/dev/null | grep -q true \
  || alarm "container cloudflared parado"

disk_pct=$(df -P / | awk 'NR==2 {gsub("%", "", $5); print $5}')
case "$disk_pct" in
  ''|*[!0-9]*) alarm "leitura do uso de disco falhou" ;;
  *) [ "$disk_pct" -lt "$DISK_ALERT_PCT" ] || alarm "disco em ${disk_pct}%" ;;
esac

mem_kb=$(awk '/^MemAvailable/ {print $2}' /proc/meminfo)
case "$mem_kb" in
  ''|*[!0-9]*) alarm "leitura de memória falhou" ;;
  *) [ "$mem_kb" -ge "$MEM_ALERT_KB" ] || alarm "memória disponível baixa (${mem_kb} kB)" ;;
esac

if [ ! -d "$BACKUP_DIR" ]; then
  alarm "diretório de backup ausente ($BACKUP_DIR)"
else
  if [ -z "$(find "$BACKUP_DIR" -maxdepth 1 -name '*.dump' -mmin -$((BACKUP_MAX_AGE_H * 60)) | head -1)" ]; then
    alarm "sem backup nas últimas ${BACKUP_MAX_AGE_H}h"
  fi
  STATUS_FILE="$BACKUP_DIR/last-status"
  if [ ! -f "$STATUS_FILE" ]; then
    alarm "last-status do backup ausente"
  else
    status=$(cut -d' ' -f1 "$STATUS_FILE")
    status_age_h=$(( ( $(date +%s) - $(stat -c %Y "$STATUS_FILE") ) / 3600 ))
    case "$status" in
      ok) [ "$status_age_h" -lt 26 ] || alarm "último backup ok tem ${status_age_h}h" ;;
      running) [ "$status_age_h" -lt 2 ] || alarm "backup travado há ${status_age_h}h" ;;
      *) alarm "último backup: $(cat "$STATUS_FILE")" ;;
    esac
  fi
fi

exit 0
