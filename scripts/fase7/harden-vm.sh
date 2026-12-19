#!/usr/bin/env bash
# Hardening da VM do CGL (idempotente):
#   - desativa rpcbind (porta 111 desnecessária);
#   - restringe CORS ao domínio canônico do site;
#   - liga o rate limiter do Directus e confia em 1 proxy (cloudflared)
#     para limitar por IP real do visitante;
#   - reinicia o Directus e confere o /server/health.
set -euo pipefail

ENV_FILE=${ENV_FILE:-/opt/cgl/.env}
STAMP=$(date +%Y%m%d-%H%M%S)

log() { echo "[$(date -Is)] $*"; }

# 1. rpcbind (não usado; 111 estava escutando em 0.0.0.0)
sudo systemctl disable --now rpcbind.socket rpcbind.service 2>/dev/null || true
log "rpcbind: $(systemctl is-active rpcbind 2>/dev/null || true) (esperado: inactive)"

# 1b. SSH: sem login root (chave já é exigida para ubuntu)
SSHD_CONF=/etc/ssh/sshd_config.d/99-cgl-hardening.conf
if [ ! -f "$SSHD_CONF" ]; then
  echo 'PermitRootLogin no' | sudo tee "$SSHD_CONF" >/dev/null
else
  sudo sed -i 's/^#\?PermitRootLogin .*/PermitRootLogin no/' "$SSHD_CONF"
  grep -q '^PermitRootLogin' "$SSHD_CONF" || echo 'PermitRootLogin no' | sudo tee -a "$SSHD_CONF" >/dev/null
fi
sudo sshd -t || { log "sshd -t falhou; configuração não recarregada"; exit 1; }
sudo systemctl reload ssh
effective=$(sudo sshd -T | grep -i '^permitrootlogin' || true)
log "PermitRootLogin efetivo: ${effective:-desconhecido}"
echo "$effective" | grep -qi '^permitrootlogin no$' || { log "AVISO: PermitRootLogin não ficou 'no'"; exit 1; }

# 2. .env (backup antes, com o mesmo modo 600 e retenção dos 3 últimos)
install -m 600 "$ENV_FILE" "$ENV_FILE.bak-$STAMP"
ls -1t "$ENV_FILE".bak-* 2>/dev/null | tail -n +4 | xargs -r rm -f
set_env() {
  local key=$1 value=$2
  if grep -q "^$key=" "$ENV_FILE"; then
    sed -i "s|^$key=.*|$key=$value|" "$ENV_FILE"
  else
    printf '%s=%s\n' "$key" "$value" >> "$ENV_FILE"
  fi
}
set_env CORS_ORIGIN "https://cgldecoracoes.com.br"
set_env RATE_LIMITER_ENABLED "true"
set_env RATE_LIMITER_POINTS "300"
set_env RATE_LIMITER_DURATION "60"
set_env IP_TRUST_PROXY "1"
chmod 600 "$ENV_FILE"
log "CORS restrito ao domínio; rate limiter do Directus ligado"

# 3. Reinicia o Directus (necessário para aplicar .env e limpar cache de permissões)
cd /opt/cgl
docker compose up -d directus
for _ in $(seq 1 90); do
  if curl -fsS --max-time 5 http://127.0.0.1:8055/server/health >/dev/null 2>&1; then
    log "Directus saudável após restart"
    exit 0
  fi
  sleep 2
done
log "Directus não respondeu após o restart"
exit 1
