# ============================================================
# Hardening da zona cgldecoracoes.com.br no Cloudflare via API:
#   - SSL/TLS: modo strict, Always Use HTTPS, TLS mínimo 1.2;
#   - rate limiting (plano Free: 1 regra, janela de 10 s, bloqueio de 10 s)
#     para /auth/ do admin: 5 requisições/10 s por IP.
# Lê o token OAuth já usado pelo cf CLI (nada de segredo no repositório).
# Uso: powershell -File scripts/fase7/cf-hardening.ps1
# ============================================================
$ErrorActionPreference = "Stop"
# Garante token OAuth válido: o cf CLI renova o token e grava no config.
cf auth whoami *> $null
$cfgPath = Join-Path $env:APPDATA "xdg.config\cloudflare\config\default.json"
$token = (Get-Content $cfgPath -Raw | ConvertFrom-Json).oauth_token
$headers = @{ Authorization = "Bearer $token" }
$base = "https://api.cloudflare.com/client/v4"

$zones = Invoke-RestMethod -Uri "$base/zones?name=cgldecoracoes.com.br" -Headers $headers
$zone = $zones.result[0].id
if (-not $zone) { throw "zona cgldecoracoes.com.br não encontrada" }
Write-Host "zone: $zone ($($zones.result[0].status))"

# 1. Configurações de TLS/HTTPS
$settings = @{ ssl = "strict"; always_use_https = "on"; min_tls_version = "1.2" }
foreach ($name in $settings.Keys) {
    $body = @{ value = $settings[$name] } | ConvertTo-Json
    $r = Invoke-RestMethod -Method Patch -Uri "$base/zones/$zone/settings/$name" -Headers $headers -Body $body -ContentType "application/json"
    Write-Host "setting $name = $($r.result.value)"
}

# 2. Rate limiting para /auth/ (login do admin)
# No plano Free a expressão só pode usar campos de caminho (host não está
# disponível), então a regra vale para a zona inteira em /auth/ - o site público
# não usa esse caminho.
$desc = "CGL: limite de tentativas em /auth/ do admin"
$rule = @{
    description = $desc
    expression  = 'starts_with(http.request.uri.path, "/auth/")'
    action      = "block"
    enabled     = $true
    ratelimit   = @{
        characteristics     = @("cf.colo.id", "ip.src")
        period              = 10
        requests_per_period = 5
        mitigation_timeout  = 10
    }
}
$entryUri = "$base/zones/$zone/rulesets/phases/http_ratelimit/entrypoint"
$entry = $null
try {
    $entry = Invoke-RestMethod -Uri $entryUri -Headers $headers
} catch {
    if ($_.Exception.Response.StatusCode.value__ -ne 404) { throw }
}

if (-not $entry) {
    $body = @{ rules = @($rule) } | ConvertTo-Json -Depth 8
    $r = Invoke-RestMethod -Method Put -Uri $entryUri -Headers $headers -Body $body -ContentType "application/json"
    Write-Host "rate limit criado: $($r.result.rules[0].id)"
} else {
    $existing = $entry.result.rules | Where-Object { $_.description -eq $desc } | Select-Object -First 1
    $body = $rule | ConvertTo-Json -Depth 8
    if ($existing) {
        $r = Invoke-RestMethod -Method Patch -Uri "$base/zones/$zone/rulesets/$($entry.result.id)/rules/$($existing.id)" -Headers $headers -Body $body -ContentType "application/json"
        Write-Host "rate limit atualizado: $($r.result.id)"
    } else {
        $r = Invoke-RestMethod -Method Post -Uri "$base/zones/$zone/rulesets/$($entry.result.id)/rules" -Headers $headers -Body $body -ContentType "application/json"
        Write-Host "rate limit adicionado: $($r.result.id)"
    }
}

# 3. Resumo
$final = Invoke-RestMethod -Uri $entryUri -Headers $headers
$final.result.rules | ForEach-Object {
    Write-Host "regra: $($_.description) | $($_.expression) | $($_.ratelimit.requests_per_period)/$($_.ratelimit.period)s | bloqueio $($_.ratelimit.mitigation_timeout)s"
}
