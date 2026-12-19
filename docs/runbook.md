# CGL · Runbook de operação

> Documento operacional complementar ao `docs/arquitetura-e-plano.md` (plano e andamento).
> Infra atual: Cloudflare (DNS/Pages/R2/Tunnel) + VM Oracle Always Free (Ubuntu 24.04; use o host do ambiente indicado no cofre)
> rodando Directus 11 + PostgreSQL 16 + optimizer + cloudflared via Docker Compose em `/opt/cgl`.

## 1 · Backup

Automação (VM):

| Item | Definição |
|---|---|
| Script | `/opt/cgl/scripts/backup.sh` (fonte: `scripts/fase7/backup.sh`) |
| Cron | diário às 03:00 (`crontab -l` do usuário `ubuntu`) |
| Conteúdo | `pg_dump` (formato custom), schema snapshot do Directus (YAML) e export JSON do conteúdo público |
| Destino | bucket privado `cgl-backups` no R2: `pg/`, `schema/`, `content/` (`daily/` e `monthly/`) |
| Retenção | 30 diários + 12 mensais no R2; 7 dias locais em `/opt/cgl/backups` |
| Log | `/home/ubuntu/cgl-backup.log` (rotacionado semanalmente) |
| Estado | `/opt/cgl/backups/last-status` (`ok`/`failed`), lido pelo healthcheck |
| Alarme | webhook `ALARM_WEBHOOK_URL` em `/opt/cgl/.env` (opcional; ainda não configurado) |

Conferir o último backup:

```bash
ssh -i ~/.ssh/id_ed25519 ubuntu@vm.example.com
tail -5 ~/cgl-backup.log
rclone lsf r2:cgl-backups/pg/daily | sort | tail -3
```

Rodar manualmente: `bash /opt/cgl/scripts/backup.sh`.

> O dump é nomeado por dia (`cgl-AAAA-MM-DD.dump`): uma execução manual no mesmo dia sobrescreve o objeto do dia com um dump mais novo (o `flock` impede execuções simultâneas e uma execução pulada não altera o `last-status`).

> O rclone às vezes registra um `501 Not Implemented` na primeira tentativa de upload ao R2 e conclui na repetição automática (`Attempt 2/3 succeeded`). Se o log terminar em `backup concluído` e o objeto existir no R2, não há ação necessária.

## 2 · Restore

Restore de produção (em caso de perda da VM/banco) — resumo:

1. Subir a VM nova e o stack (`infra/docker-compose.yml` + `.env` do cofre).
2. Baixar o dump mais recente (e o `.env` do cofre):
   ```bash
   mkdir -p /opt/cgl/restore
   rclone copy r2:cgl-backups/pg/daily/cgl-<data>.dump /opt/cgl/restore/
   ```
3. Parar o Directus e restaurar no Postgres do compose:
   ```bash
   cd /opt/cgl && docker compose stop directus
   docker cp /opt/cgl/restore/cgl-<data>.dump cgl-postgres-1:/tmp/restore.dump
   docker exec cgl-postgres-1 pg_restore -U cgl -d cgl --no-owner --role=cgl --clean --if-exists /tmp/restore.dump
   docker compose start directus
   ```
4. Conferir `curl http://127.0.0.1:8055/server/health` e o painel.
5. As mídias ficam no R2 (`cgl-media`) e voltam sozinhas com o `.env` correto.

Teste de restore (não toca na produção):

```bash
bash /opt/cgl/scripts/restore-test.sh
```

O script baixa o último dump do R2 (confere o sha256 do manifesto), restaura num Postgres descartável, compara as contagens das tabelas principais com as contagens gravadas no momento do backup, sobe um Directus descartável (env mínimo, storage local) sobre o banco restaurado e valida `/server/health` + `/items/projects`. Resultado esperado: `PASS`. Rodar trimestralmente (ou após qualquer mudança grande no banco), de preferência fora do horário de pico: ele não altera a produção, mas usa a memória da mesma VM.

> O `.env` contém segredos e **não** vai para o R2. Ele deve ser guardado num cofre (gerenciador de senhas) do cliente/dev. Na VM ele tem permissão `600`.

## 3 · Monitoramento e alertas

Na VM (cron de 5 em 5 minutos):

- `/opt/cgl/scripts/healthcheck.sh` (fonte: `scripts/fase7/healthcheck.sh`) verifica `/server/health` do Directus, cloudflared, disco (≥80%), memória disponível e idade do último backup.
- Falhas vão para `/home/ubuntu/cgl-health.log` e, se `ALARM_WEBHOOK_URL` estiver definido, para o webhook (no máximo 1 alarme por hora).

Externo (UptimeRobot ou Better Stack — criação manual, precisa de conta do usuário):

1. Criar conta gratuita e um contato de alerta (e-mail/WhatsApp).
2. Monitor HTTP(s) do site: `https://cgldecoracoes.com.br` (enquanto o DNS não estiver ativo: `https://cgl-site-bmz.pages.dev`).
3. Monitor HTTP(s) do admin: `https://admin.cgldecoracoes.com.br/server/health` (público; as apps de Access cobrem apenas `/admin` e `/auth`).
4. Intervalo 5 min, alerta na queda e na recuperação.

> UptimeRobot precisa de conta externa; a automação fica pendente da API key do usuário.

## 4 · Hardening aplicado

| Item | Estado |
|---|---|
| SSH só por chave, root sem login (`PermitRootLogin no`), fail2ban ativo | ✅ |
| `ufw` só 22/tcp; Security List da OCI limitada ao IP do admin | ✅ |
| `rpcbind`/porta 111 desativados | ✅ |
| Portas do Directus/optimizer apenas em `127.0.0.1` | ✅ |
| CORS restrito a `https://cgldecoracoes.com.br` | ✅ |
| Rate limiter do Directus (`300 req/min` por IP real; `IP_TRUST_PROXY=1`) | ✅ |
| Rate limiting Cloudflare em `/auth/` (5 req/10 s por IP, bloqueio de 10 s) | ✅ configurado (só vale com a zona ativa) |
| SSL/TLS da zona: `strict`, Always Use HTTPS, TLS mínimo 1.2 | ✅ configurado (só vale com a zona ativa) |
| Cloudflare Access no painel | ⚠️ IdP One-time PIN e policy `Equipe CGL` criados; apps `/admin` e `/auth` bloqueadas até a zona estar ativa |
| Senha forte do admin Directus | ✅ (gerada no bootstrap, ~23 caracteres; trocar no primeiro login e guardar no cofre) |
| Backup do `.env` em cofre | ⚠️ pendente do usuário |
| Aviso de privacidade no formulário do site | ✅ (texto no formulário de orçamento) |

### Acesso ao painel

- URL: `https://admin.cgldecoracoes.com.br/admin` (quando o DNS estiver ativo).
- Login em duas camadas: Cloudflare Access (One-time PIN por e-mail) + Directus.
- A lista de e-mails autorizados é definida na policy Equipe CGL no Cloudflare Access. Ao provisionar a policy, configure `CGL_ACCESS_EMAILS` conforme o README.
- Team domain do Access: `cgl-decoracoes.cloudflareaccess.com`.
- Acesso alternativo sem DNS: túnel SSH `ssh -L 8055:127.0.0.1:8055 ubuntu@vm.example.com` e abrir `http://localhost:8055`.

### Conteúdo do site

- **Serviços**: os cards vêm da coleção `services` (título, descrição, tags, ícone e `image`). O campo `image` é opcional: escolha uma imagem da biblioteca ou suba uma nova; ela aparece no topo do card via `?width=900&format=webp`. Aceita JPEG/PNG/WebP/AVIF/HEIC (SVG é barrado pela allow-list de MIME).
- **Portfólio**: capas e galerias vêm de `projects`; o filtro usa `category` (gesso, drywall, divisórias, sanca, forro).
- **Credencial de automação**: scripts que autenticam como admin usam `ADMIN_PASSWORD` de `/opt/cgl/.env`. Se a senha for trocada no painel, o `.env` fica desatualizado (em 19/12 o login passou a retornar `INVALID_CREDENTIALS`) e as automações param até atualizar o `.env` ou usar um token estático.

## 5 · Atualizações mensais

```bash
ssh -i ~/.ssh/id_ed25519 ubuntu@vm.example.com
bash /opt/cgl/scripts/backup.sh                 # backup antes
cd /opt/cgl
docker compose pull
docker compose up -d
sudo apt update && sudo apt upgrade             # security updates também são automáticos
```

Depois: Lighthouse no site, login no admin e teste de upload de imagem.

## 6 · Pendências do usuário

- Delegar os nameservers de `cgldecoracoes.com.br` para `nash.ns.cloudflare.com` / `vivienne.ns.cloudflare.com` (registrador).
- Com a zona ativa: anexar o domínio ao Pages, criar as apps de Access (`powershell -File scripts/fase7/cf-access.ps1`), anexar `media.cgldecoracoes.com.br` ao bucket e validar HTTPS.
- Criar conta do UptimeRobot (ou Better Stack) e os dois monitores.
- Guardar o `.env` da VM num cofre.
- Definir `ALARM_WEBHOOK_URL` (Discord/Telegram/e-mail) para os alarmes do healthcheck e do backup.
