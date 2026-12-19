# ============================================================
# Copia os scripts da Fase 7 para a VM e roda a instalação
# (cron do backup/healthcheck + logrotate).
# Uso: powershell -File scripts/fase7/deploy.ps1
# ============================================================
$ErrorActionPreference = "Stop"
$key = Join-Path $env:USERPROFILE ".ssh\id_ed25519"
$target = $env:CGL_VM_SSH_TARGET
if (-not $target) { throw "Defina CGL_VM_SSH_TARGET (ex.: ubuntu@vm.example.com)." }
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path

scp -i $key "$dir/backup.sh" "$dir/healthcheck.sh" "$dir/restore-test.sh" "$dir/install-vm.sh" "${target}:/opt/cgl/scripts/"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

ssh -o BatchMode=yes -o ConnectTimeout=20 -i $key $target "bash /opt/cgl/scripts/install-vm.sh"
exit $LASTEXITCODE
