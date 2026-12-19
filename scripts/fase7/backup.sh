#!/usr/bin/env bash
# Backup diário do CGL (roda na VM):
#   1. pg_dump do Postgres (formato custom, já comprimido) + contagens das tabelas
#      principais (base confiável para o restore-test) + upload imediato ao R2;
#   2. schema snapshot do Directus (YAML) e export do conteúdo público via API;
#   3. manifesto com checksums do que foi confirmado no R2;
#   4. cópia mensal (recriada a qualquer momento se faltar) e retenção:
#      30 diários + 12 mensais no R2, 7 dias locais;
#   5. arquivo de estado (last-status) lido pelo healthcheck.
# Agendado no cron às 03:00, com lock para não rodar em paralelo.
# Falhas disparam alarme se ALARM_WEBHOOK_URL existir.
# Schema/conteúdo são tolerantes: se falharem, o dump do banco já está no R2 e o
# script termina com erro 1 (backup parcial), sem perder o backup principal.
set -euo pipefail

ENV_FILE=${ENV_FILE:-/opt/cgl/.env}
BACKUP_DIR=${BACKUP_DIR:-/opt/cgl/backups}
R2_BACKUPS=${R2_BACKUPS:-r2:cgl-backups}
DIRECTUS_URL=${DIRECTUS_URL:-http://127.0.0.1:8055}
LOCAL_KEEP_DAYS=${LOCAL_KEEP_DAYS:-7}
DAILY_KEEP_DAYS=${DAILY_KEEP_DAYS:-30}
MONTHLY_KEEP_DAYS=${MONTHLY_KEEP_DAYS:-395}
LOCK_FILE=${LOCK_FILE:-/opt/cgl/.backup.lock}
CORE_TABLES=${CORE_TABLES:-"directus_collections directus_fields directus_permissions directus_users projects services testimonials faq settings site_seo"}

STAMP=$(date +%Y-%m-%d)
MONTH=$(date +%Y-%m)
TS=$(date +%Y%m%d-%H%M%S)
PARTIAL=0
SCHEMA_OK=0
CONTENT_OK=0

get_env() { grep -m1 "^$1=" "$ENV_FILE" | cut -d= -f2- || true; }
ALARM_WEBHOOK_URL=${ALARM_WEBHOOK_URL:-$(get_env ALARM_WEBHOOK_URL)}

log() { echo "[$(date -Is)] $*"; }

alarm() {
  local msg="Backup CGL falhou: $*"
  echo "$msg" >&2
  if [ -n "${ALARM_WEBHOOK_URL:-}" ]; then
    curl -fsS -X POST "$ALARM_WEBHOOK_URL" -H 'Content-Type: application/json' \
      -d "{\"text\":\"$msg\"}" >/dev/null || echo "falha ao enviar o alarme" >&2
  fi
}

WORK=$(mktemp -d)
STATUS_ENABLED=0
cleanup() {
  local code=$?
  if [ "$STATUS_ENABLED" = 1 ]; then
    mkdir -p "$BACKUP_DIR"
    if [ "$code" -eq 0 ]; then
      echo "ok $(date -Is)" > "$BACKUP_DIR/last-status" || true
    else
      echo "failed($code) $(date -Is)" > "$BACKUP_DIR/last-status" || true
    fi
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'alarm "erro na linha $LINENO"' ERR

# Lock: uma execução por vez (cron + execuções manuais)
exec 9>"$LOCK_FILE"
flock -n 9 || { log "outra execução do backup está em andamento; saindo"; exit 0; }
STATUS_ENABLED=1
echo "running $(date -Is)" > "$BACKUP_DIR/last-status" || true

mkdir -p "$BACKUP_DIR/schema" "$BACKUP_DIR/content"
log "backup iniciado ($STAMP)"

# 1. Postgres: dump + contagens + upload imediato (parte crítica)
docker exec cgl-postgres-1 pg_dump -U cgl -d cgl -Fc -f "/tmp/cgl-$TS.dump"
docker cp "cgl-postgres-1:/tmp/cgl-$TS.dump" "$BACKUP_DIR/cgl-$STAMP.dump"
docker exec cgl-postgres-1 rm -f "/tmp/cgl-$TS.dump"
rclone copyto "$BACKUP_DIR/cgl-$STAMP.dump" "$R2_BACKUPS/pg/daily/cgl-$STAMP.dump"
log "dump do banco enviado ao R2"

# Contagens no momento do dump (o restore-test compara com estas, não com a produção ao vivo).
# Elas não são lidas no mesmo snapshot do pg_dump: uma edição nos segundos entre o dump
# e a contagem pode gerar falso divergência no restore-test - nesse caso, rode um backup novo.
{
  echo "{"
  sep=""
  for t in $CORE_TABLES; do
    c=$(docker exec cgl-postgres-1 psql -U cgl -d cgl -t -A -c "select count(*) from \"$t\"" 2>/dev/null || echo null)
    printf '%s  "%s": %s\n' "$sep" "$t" "$c"
    sep=","
  done
  echo "}"
} > "$BACKUP_DIR/cgl-$STAMP.counts.json"
rclone copyto "$BACKUP_DIR/cgl-$STAMP.counts.json" "$R2_BACKUPS/pg/daily/cgl-$STAMP.counts.json"

# 2. Schema snapshot (tolerante)
if docker exec -w /directus cgl-directus-1 node cli.js schema snapshot --yes --format yaml "/tmp/schema-$TS.yaml" >/dev/null \
   && docker cp "cgl-directus-1:/tmp/schema-$TS.yaml" "$BACKUP_DIR/schema/schema-$STAMP.yaml" \
   && docker exec cgl-directus-1 rm -f "/tmp/schema-$TS.yaml"; then
  if rclone copyto "$BACKUP_DIR/schema/schema-$STAMP.yaml" "$R2_BACKUPS/schema/daily/schema-$STAMP.yaml"; then
    SCHEMA_OK=1
  else
    alarm "upload do schema falhou"; PARTIAL=1
  fi
else
  alarm "schema snapshot falhou"
  PARTIAL=1
fi

# 3. Conteúdo público via API (tolerante; independente do formato do banco)
if python3 - "$DIRECTUS_URL" "$BACKUP_DIR/content/content-$STAMP.json" <<'PY'
import json, sys, urllib.request
base, out = sys.argv[1].rstrip('/'), sys.argv[2]
collections = ["projects", "services", "testimonials", "faq", "settings", "site_seo"]
data = {}
for name in collections:
    with urllib.request.urlopen(f"{base}/items/{name}?limit=-1", timeout=30) as resp:
        data[name] = json.load(resp).get("data")
with open(out, "w", encoding="utf-8") as fh:
    json.dump(data, fh, ensure_ascii=False, indent=2)
PY
then
  if rclone copyto "$BACKUP_DIR/content/content-$STAMP.json" "$R2_BACKUPS/content/daily/content-$STAMP.json"; then
    CONTENT_OK=1
  else
    alarm "upload do conteúdo falhou"; PARTIAL=1
  fi
else
  alarm "export de conteúdo falhou"
  PARTIAL=1
fi

# 4. Manifesto com checksums apenas do que foi confirmado no R2
{
  echo "date: $TS"
  echo "host: $(hostname)"
  echo "dump_sha256: $(sha256sum "$BACKUP_DIR/cgl-$STAMP.dump" | cut -d' ' -f1)"
  if [ "$SCHEMA_OK" = 1 ]; then
    echo "schema_sha256: $(sha256sum "$BACKUP_DIR/schema/schema-$STAMP.yaml" | cut -d' ' -f1)"
  fi
  if [ "$CONTENT_OK" = 1 ]; then
    echo "content_sha256: $(sha256sum "$BACKUP_DIR/content/content-$STAMP.json" | cut -d' ' -f1)"
  fi
} > "$BACKUP_DIR/cgl-$STAMP.manifest"
rclone copyto "$BACKUP_DIR/cgl-$STAMP.manifest" "$R2_BACKUPS/pg/daily/cgl-$STAMP.manifest"

# 5. Cópia mensal: se o mês ainda não tem, copia o backup mais recente
ensure_monthly() { # <arquivo local> <destino remoto>
  local src=$1 remote=$2 dir file
  dir=$(dirname "$remote"); file=$(basename "$remote")
  rclone lsf "$dir" --files-only 2>/dev/null | grep -qx "$file" && return 0
  rclone copyto "$src" "$remote" || { alarm "cópia mensal falhou: $remote"; PARTIAL=1; }
  log "cópia mensal gravada: $remote"
}
ensure_monthly "$BACKUP_DIR/cgl-$STAMP.dump"      "$R2_BACKUPS/pg/monthly/cgl-$MONTH.dump"
ensure_monthly "$BACKUP_DIR/cgl-$STAMP.counts.json" "$R2_BACKUPS/pg/monthly/cgl-$MONTH.counts.json"
ensure_monthly "$BACKUP_DIR/cgl-$STAMP.manifest"  "$R2_BACKUPS/pg/monthly/cgl-$MONTH.manifest"
if [ "$SCHEMA_OK" = 1 ]; then
  ensure_monthly "$BACKUP_DIR/schema/schema-$STAMP.yaml" "$R2_BACKUPS/schema/monthly/schema-$MONTH.yaml"
fi
if [ "$CONTENT_OK" = 1 ]; then
  ensure_monthly "$BACKUP_DIR/content/content-$STAMP.json" "$R2_BACKUPS/content/monthly/content-$MONTH.json"
fi

# 6. Retenção (falha vira alarme, não silêncio)
prune() {
  rclone delete "$@" || { alarm "retenção falhou: $*"; PARTIAL=1; }
}
prune "$R2_BACKUPS/pg/daily"      --min-age "${DAILY_KEEP_DAYS}d"
prune "$R2_BACKUPS/schema/daily"  --min-age "${DAILY_KEEP_DAYS}d"
prune "$R2_BACKUPS/content/daily" --min-age "${DAILY_KEEP_DAYS}d"
prune "$R2_BACKUPS/pg/monthly"      --min-age "${MONTHLY_KEEP_DAYS}d"
prune "$R2_BACKUPS/schema/monthly"  --min-age "${MONTHLY_KEEP_DAYS}d"
prune "$R2_BACKUPS/content/monthly" --min-age "${MONTHLY_KEEP_DAYS}d"
find "$BACKUP_DIR" -type f -mtime +"$LOCAL_KEEP_DAYS" -delete

# 7. Verificação do upload do dump
rclone lsf "$R2_BACKUPS/pg/daily" --files-only | grep -qx "cgl-$STAMP.dump" \
  || { alarm "dump cgl-$STAMP.dump não encontrado no R2 após o upload"; exit 1; }

if [ "$PARTIAL" -ne 0 ]; then
  log "backup PARCIAL: dump do banco salvo, mas schema/conteúdo/retenção tiveram falha"
  exit 1
fi
log "backup concluído: cgl-$STAMP.dump ($(du -h "$BACKUP_DIR/cgl-$STAMP.dump" | cut -f1))"
