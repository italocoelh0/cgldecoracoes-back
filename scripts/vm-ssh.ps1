# ============================================================
# Conecta na VM do CGL (ou roda um comando remoto).
# Uso: powershell -File scripts/vm-ssh.ps1 ["comando remoto"]
# Requer: CGL_VM_SSH_TARGET e VM alcançável na porta 22.
# ============================================================
param([string]$Command = "")
$key = Join-Path $env:USERPROFILE ".ssh\id_ed25519"
$host_ = $env:CGL_VM_SSH_TARGET
if (-not $host_) { throw "Defina CGL_VM_SSH_TARGET (ex.: ubuntu@vm.example.com)." }
$sshArgs = @("-o", "BatchMode=yes", "-o", "ConnectTimeout=20", "-i", $key, $host_)
if ($Command) { $sshArgs += $Command }
& ssh @sshArgs
exit $LASTEXITCODE
