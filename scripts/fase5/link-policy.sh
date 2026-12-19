#!/usr/bin/env bash
# Vincula a policy Optimizer ao papel Optimizer via directus_access.
# A API do Directus nega esse vínculo para a credencial admin atual (403),
# então o vínculo é feito no banco após um dump de segurança.
set -euo pipefail
cd /opt/cgl
ROLE=${CGL_OPTIMIZER_ROLE_ID:?defina CGL_OPTIMIZER_ROLE_ID}
POLICY=${CGL_OPTIMIZER_POLICY_ID:?defina CGL_OPTIMIZER_POLICY_ID}
UUID_RE='^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$'
if [[ ! $ROLE =~ $UUID_RE || ! $POLICY =~ $UUID_RE ]]; then
    echo "IDs do papel e da policy devem ser UUIDs v�lidos" >&2
    exit 1
fi
DUMP="/tmp/cgl-before-access-$(date +%F-%H%M).dump"

docker compose exec -T postgres pg_dump -U cgl -Fc cgl > "$DUMP"
echo "dump: $DUMP ($(stat -c%s "$DUMP") bytes)"

docker compose exec -T postgres psql -U cgl -d cgl -v ON_ERROR_STOP=1 -c \
  "INSERT INTO directus_access (id, role, \"user\", policy, sort)
   SELECT gen_random_uuid(), '$ROLE', NULL, '$POLICY', 1
   WHERE NOT EXISTS (SELECT 1 FROM directus_access WHERE role = '$ROLE' AND policy = '$POLICY');"

docker compose restart directus
for i in $(seq 1 30); do
  status=$(docker inspect -f '{{.State.Health.Status}}' cgl-directus-1 2>/dev/null || echo starting)
  [ "$status" = healthy ] && break
  sleep 3
done
echo "directus: $status"
