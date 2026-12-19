#!/usr/bin/env bash
# Executa na VM quando as credenciais S3 do R2 existirem.
# Uso (sem ecoar segredos no histórico, prefira um arquivo 600):
#   set -a; . ~/r2-credentials.env; set +a
#   bash /opt/cgl/scripts/fase5/enable-r2.sh
# Variáveis: R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, R2_ACCOUNT_ID (obrigatório),
#             R2_BUCKET (padrão cgl-media), R2_BACKUP_BUCKET (padrão cgl-backups)
set -euo pipefail
: "${R2_ACCESS_KEY_ID:?defina R2_ACCESS_KEY_ID}"
: "${R2_SECRET_ACCESS_KEY:?defina R2_SECRET_ACCESS_KEY}"
ENV_FILE=${ENV_FILE:-/opt/cgl/.env}
ACCOUNT_ID=${R2_ACCOUNT_ID:?defina R2_ACCOUNT_ID}
BUCKET=${R2_BUCKET:-cgl-media}
BACKUP_BUCKET=${R2_BACKUP_BUCKET:-cgl-backups}
ENDPOINT="https://${ACCOUNT_ID}.r2.cloudflarestorage.com"

python3 - "$ENV_FILE" "$R2_ACCESS_KEY_ID" "$R2_SECRET_ACCESS_KEY" "$ENDPOINT" "$BUCKET" <<'PY'
import sys
path, key, secret, endpoint, bucket = sys.argv[1:]
wanted = {
    'STORAGE_LOCATIONS': 'r2',
    'STORAGE_R2_DRIVER': 's3',
    'STORAGE_R2_KEY': key,
    'STORAGE_R2_SECRET': secret,
    'STORAGE_R2_BUCKET': bucket,
    'STORAGE_R2_REGION': 'auto',
    'STORAGE_R2_ENDPOINT': endpoint,
}
lines = open(path, encoding='utf-8').read().splitlines()
seen = set()
out = []
for line in lines:
    if '=' in line and not line.lstrip().startswith('#'):
        k = line.split('=', 1)[0]
        if k in wanted:
            out.append(f'{k}={wanted[k]}')
            seen.add(k)
            continue
    out.append(line)
for k, v in wanted.items():
    if k not in seen:
        out.append(f'{k}={v}')
open(path, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
print('variáveis R2 atualizadas em', path)
PY

# rclone para o janitor e backups (não imprime a configuração).
rclone config create r2 s3 \
  provider=Cloudflare \
  access_key_id="$R2_ACCESS_KEY_ID" \
  secret_access_key="$R2_SECRET_ACCESS_KEY" \
  endpoint="$ENDPOINT" \
  acl=private \
  no_check_bucket=true >/dev/null
echo "remote rclone 'r2' configurado"

cd /opt/cgl
docker compose up -d directus
echo "Directus reiniciado com storage R2; valide com scripts/fase5/test-real.sh"
