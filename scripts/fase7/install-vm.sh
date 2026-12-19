#!/usr/bin/env bash
# Instala na VM os scripts da Fase 7 (já copiados para /opt/cgl/scripts):
# cron do backup (03:00) e do healthcheck (5 min) + rotação de logs.
set -euo pipefail

DIR=/opt/cgl/scripts
chmod +x "$DIR/backup.sh" "$DIR/healthcheck.sh" "$DIR/restore-test.sh"
sed -i 's/\r$//' "$DIR"/*.sh

CRON_BACKUP='0 3 * * * /opt/cgl/scripts/backup.sh >> /home/ubuntu/cgl-backup.log 2>&1'
CRON_HEALTH='*/5 * * * * /opt/cgl/scripts/healthcheck.sh >> /home/ubuntu/cgl-health.log 2>&1'
( crontab -l 2>/dev/null | grep -vF 'cgl-backup.log' | grep -vF 'cgl-health.log' || true; echo "$CRON_BACKUP"; echo "$CRON_HEALTH" ) | crontab -

sudo tee /etc/logrotate.d/cgl >/dev/null <<'EOF'
/home/ubuntu/cgl-*.log {
  weekly
  rotate 4
  compress
  missingok
  notifempty
  copytruncate
}
EOF

echo "crontab:"
crontab -l
echo "logrotate:"
sudo logrotate --debug /etc/logrotate.d/cgl 2>&1 | grep -E 'considering|rotating|log needs' | head -10 || true
