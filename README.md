# CGL Decorações — Backend

Infraestrutura do CMS Directus, PostgreSQL, Cloudflare Tunnel e serviço de otimização de imagens. Repositório: https://github.com/italocoelh0/cgldecoracoes-back

## Organização

- `infra/docker-compose.yml`: serviços Docker.
- `infra/.env.example`: modelo de configuração. Copie para `infra/.env` e preencha com valores do ambiente, armazenando segredos no cofre.
- `infra/optimizer/`: serviço Node.js e Sharp.
- `infra/directus/extensions/`: código-fonte da extensão de upload comprimido.
- `infra/directus/schema/`: estrutura de coleções, campos e relações do CMS.
- `scripts/`: manutenção, configuração, testes e backup na VM. Os scripts de fases anteriores podem alterar o ambiente; consulte cada arquivo antes de executar.
- `docs/runbook.md`: operação e recuperação do ambiente.

## Execução

A partir de `infra/`, verifique `docker compose config` e execute `docker compose up -d` no ambiente configurado. O painel do Directus escuta na porta 8055 localmente. Para preparar a extensão, execute `npm ci` e `npm run build` em `infra/directus/extensions/cgl-compressed-upload`; disponibilize a extensão compilada no volume `./directus/extensions` usado pelo Compose.

O schema documenta a estrutura, mas usuários, permissões, fluxos e conteúdo existentes dependem da restauração do backup autorizado. Consulte o runbook para reconstruir o ambiente. O frontend consome a API pública do Directus por HTTPS.

[Frontend](https://github.com/italocoelh0/cgldecoracoes-front)

## Atualização do schema

O snapshot YAML foi exportado do Directus 11.17.4 (PostgreSQL) em 19/12/2026. Após mudanças de modelagem, execute na VM:

```sh
docker exec -w /directus cgl-directus-1 node cli.js schema snapshot --yes --format yaml /tmp/cgl-schema.yaml
docker cp cgl-directus-1:/tmp/cgl-schema.yaml /tmp/cgl-schema.yaml
```

Copie o YAML para `infra/directus/schema/schema.yaml`, revise o diff antes do commit e remova as cópias temporárias. Para aplicar em ambiente novo ou descartável, copie o snapshot ao container e use `node cli.js schema apply --yes /tmp/cgl-schema.yaml` após inicializar o Directus. Em ambiente existente, revise o diff e faça backup antes da aplicação.

Para configurar o Cloudflare Access com `scripts/fase7/cf-access.ps1`, defina `CGL_ACCESS_EMAILS` com a lista de e-mails autorizados, separados por vírgula.


## Par�metros operacionais

- `CGL_VM_SSH_TARGET`: destino SSH da VM (por exemplo `ubuntu@vm.example.com`) para `vm-ssh.ps1` e `fase7/deploy.ps1`. Consulte o host real no cofre.
- `R2_ACCOUNT_ID`: identificador da conta R2, obrigat�rio para `fase5/enable-r2.sh`; preencha tamb�m o endpoint correspondente no `.env`.
- Scripts hist�ricos da fase 5: `cleanup.py` usa `CGL_TEST_USER_ID` e opcionalmente `CGL_TEST_FILE_IDS` (lista separada por espa�os); `link-policy.sh` usa `CGL_OPTIMIZER_ROLE_ID` e `CGL_OPTIMIZER_POLICY_ID`; `fix-storage.sh` usa `CGL_LEGACY_FILE_ID`; `verify-r2-final.sh` usa `CGL_TEST_FILE_ID` e `CGL_LEGACY_FILE_ID`. Obtenha os UUIDs corretos no ambiente antes de executar.
