#!/usr/bin/env bash
# Permissões do role Public direto no Postgres (a API de permissions é restrita).
set -uo pipefail
docker exec cgl-postgres-1 psql -U cgl -d cgl -At -F ' | ' -c "
select p.name, perm.collection, perm.action,
       coalesce(perm.fields::text,'*'),
       coalesce(perm.permissions::text,''),
       coalesce(perm.validation::text,'')
from directus_permissions perm
join directus_policies p on p.id = perm.policy
order by p.name, perm.collection, perm.action;"
echo "=== acesso público? (policies sem usuário/role) ==="
docker exec cgl-postgres-1 psql -U cgl -d cgl -At -F ' | ' -c "select id, name, admin_access, app_access from directus_policies order by name;"
echo "=== CORS no .env ==="
grep -E '^(CORS|PUBLIC_URL)' /opt/cgl/.env || echo "sem config de CORS (defaults do Directus)"
