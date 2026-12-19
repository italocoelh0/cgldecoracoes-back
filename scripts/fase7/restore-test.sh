#!/usr/bin/env bash
# Teste de restore do CGL (rodar na VM, de preferência trimestral e fora de pico):
#   1. baixa o dump mais recente do R2 (cgl-backups), confere o sha256 do
#      manifesto e as contagens gravadas no momento do backup;
#   2. sobe um Postgres descartável e restaura o dump;
#   3. compara as contagens restauradas com as do backup (não com a produção
#      ao vivo, que muda durante o dia);
#   4. sobe um Directus descartável (env mínimo, storage local) contra o banco
#      restaurado e valida /server/health e a API pública de projetos;
#   5. destrói tudo ao final (containers, volumes e arquivos temporários).
# Não altera os dados/volumes da produção, mas usa a mesma VM (memória
# compartilhada) - por isso a recomendação de rodar fora do horário de pico.
set -euo pipefail

ENV_FILE=${ENV_FILE:-/opt/cgl/.env}
R2_BACKUPS=${R2_BACKUPS:-r2:cgl-backups}
NET=${NET:-cgl-restore-net}
PG_NAME=${PG_NAME:-cgl-restore-pg}
DX_NAME=${DX_NAME:-cgl-restore-directus}
PORT=${PORT:-8056}
WORK=$(mktemp -d)

cleanup() {
  docker rm -fv "$DX_NAME" "$PG_NAME" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT
docker rm -fv "$DX_NAME" "$PG_NAME" >/dev/null 2>&1 || true
docker network rm "$NET" >/dev/null 2>&1 || true

log() { echo "[$(date -Is)] $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

# 1. Dump mais recente do R2 + manifesto + contagens
rclone lsf "$R2_BACKUPS/pg/daily" --files-only > "$WORK/remote.txt"
DUMP=$(grep '\.dump$' "$WORK/remote.txt" | sort | tail -1 || true)
[ -n "$DUMP" ] || fail "nenhum dump em $R2_BACKUPS/pg/daily"
BASE=${DUMP%.dump}
log "dump selecionado: $DUMP"
rclone copyto "$R2_BACKUPS/pg/daily/$DUMP" "$WORK/$DUMP"
rclone copyto "$R2_BACKUPS/pg/daily/$BASE.counts.json" "$WORK/$BASE.counts.json" \
  || fail "contagens do backup ausentes ($BASE.counts.json); rode um backup novo"
if rclone copyto "$R2_BACKUPS/pg/daily/$BASE.manifest" "$WORK/$BASE.manifest" 2>/dev/null; then
  expected=$(grep '^dump_sha256:' "$WORK/$BASE.manifest" | cut -d' ' -f2 || true)
  actual=$(sha256sum "$WORK/$DUMP" | cut -d' ' -f1)
  [ -n "$expected" ] || fail "manifesto sem dump_sha256"
  [ "$expected" = "$actual" ] || fail "sha256 do dump divergente do manifesto"
  log "sha256 do dump confere com o manifesto"
else
  log "AVISO: manifesto ausente; seguindo sem conferir checksum"
fi

# 2. Postgres descartável + restore
docker network create "$NET" >/dev/null
docker run -d --name "$PG_NAME" --network "$NET" --memory 256m \
  -e POSTGRES_DB=cgl -e POSTGRES_USER=cgl -e POSTGRES_PASSWORD=restore-test \
  postgres:16 >/dev/null
for _ in $(seq 1 60); do
  docker exec "$PG_NAME" pg_isready -U cgl -d cgl >/dev/null 2>&1 && break
  sleep 1
done
docker exec "$PG_NAME" pg_isready -U cgl -d cgl >/dev/null 2>&1 || fail "Postgres de restore não subiu"
docker cp "$WORK/$DUMP" "$PG_NAME:/tmp/restore.dump"
docker exec "$PG_NAME" pg_restore -U cgl -d cgl --no-owner --role=cgl /tmp/restore.dump
log "restore do dump concluído"

# 3. Comparação com as contagens gravadas no backup
python3 - "$WORK/$BASE.counts.json" > "$WORK/expected.txt" <<'PY'
import json, sys
for table, count in json.load(open(sys.argv[1])).items():
    print(table, "null" if count is None else count)
PY
DIFFS=0
while read -r t expected; do
  [ "$expected" = "null" ] && { log "tabela $t: sem contagem no backup (ignorada)"; continue; }
  actual=$(docker exec "$PG_NAME" psql -U cgl -d cgl -t -A -c "select count(*) from \"$t\"" || true)
  case "$actual" in
    ''|*[!0-9]*) fail "não consegui contar a tabela $t no banco restaurado" ;;
  esac
  if [ "$expected" = "$actual" ]; then
    log "tabela $t: $actual linhas (igual ao backup)"
  else
    echo "DIVERGÊNCIA em $t: backup=$expected restaurado=$actual" >&2
    DIFFS=$((DIFFS + 1))
  fi
done < "$WORK/expected.txt"
[ "$DIFFS" -eq 0 ] || fail "$DIFFS tabela(s) divergente(s)"

# 4. Directus descartável sobre o banco restaurado (env mínimo, storage local)
KEY=$(grep -m1 '^KEY=' "$ENV_FILE" | cut -d= -f2- || true)
SECRET=$(grep -m1 '^SECRET=' "$ENV_FILE" | cut -d= -f2- || true)
[ -n "$KEY" ] && [ -n "$SECRET" ] || fail "KEY/SECRET ausentes em $ENV_FILE"
docker run -d --name "$DX_NAME" --network "$NET" --memory 384m \
  -e KEY="$KEY" -e SECRET="$SECRET" \
  -e DB_CLIENT=pg -e DB_HOST="$PG_NAME" -e DB_PORT=5432 \
  -e DB_DATABASE=cgl -e DB_USER=cgl -e DB_PASSWORD=restore-test \
  -e PUBLIC_URL="http://127.0.0.1:$PORT" \
  -e STORAGE_LOCATIONS=local -e TELEMETRY=false \
  -p "127.0.0.1:$PORT:8055" directus/directus:11 >/dev/null
HEALTH=""
for _ in $(seq 1 120); do
  HEALTH=$(curl -fsS --max-time 5 "http://127.0.0.1:$PORT/server/health" 2>/dev/null || true)
  [ -n "$HEALTH" ] && break
  sleep 2
done
[ -n "$HEALTH" ] || fail "Directus restaurado não respondeu em 240 s"
log "health do Directus restaurado: $HEALTH"
PROJECTS=$(curl -fsS --max-time 10 "http://127.0.0.1:$PORT/items/projects?limit=1" | head -c 400 || true)
echo "$PROJECTS" | grep -q '"data"' || fail "API pública de projetos não respondeu no restore"
log "API pública de projetos OK"

echo "PASS: restore reproduz banco, admin (health) e conteúdo público"
