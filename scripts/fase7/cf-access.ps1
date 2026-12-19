# ============================================================
# Access (Zero Trust) do admin do CGL via API:
#   - IdP One-time PIN (código por e-mail, sem provedor externo);
#   - policy reutilizável "Equipe CGL" (allow por e-mail);
#   - aplicações para admin.cgldecoracoes.com.br/admin e /auth.
# Idempotente: pode ser rodado de novo sem duplicar nada.
# Uso: powershell -File scripts/fase7/cf-access.ps1
# ============================================================
$ErrorActionPreference = "Stop"
# Garante token OAuth válido: o cf CLI renova o token e grava no config.
cf auth whoami *> $null
$cfgPath = Join-Path $env:APPDATA "xdg.config\cloudflare\config\default.json"
$token = (Get-Content $cfgPath -Raw | ConvertFrom-Json).oauth_token
$headers = @{ Authorization = "Bearer $token" }
$base = "https://api.cloudflare.com/client/v4"
$allowedEmails = @($env:CGL_ACCESS_EMAILS -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if (-not $allowedEmails.Count) { throw 'Defina CGL_ACCESS_EMAILS com os e-mails separados por vírgula.' }

$accounts = Invoke-RestMethod -Uri "$base/accounts" -Headers $headers
if ($accounts.result.Count -ne 1) {
    throw "esperava 1 conta Cloudflare, encontrei $($accounts.result.Count); ajuste o script ou passe o account id"
}
$acct = $accounts.result[0].id
Write-Host "account: $acct"

function Invoke-Cf($method, $uri, $body) {
    $params = @{ Method = $method; Uri = $uri; Headers = $headers }
    if ($body) {
        $params.Body = ($body | ConvertTo-Json -Depth 12)
        $params.ContentType = "application/json"
    }
    try {
        (Invoke-RestMethod @params).result
    } catch {
        $msg = $_.ErrorDetails.Message
        if (-not $msg -and $_.Exception.Response) {
            $resp = $_.Exception.Response
            if ($resp -is [System.Net.Http.HttpResponseMessage]) {
                $msg = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            } else {
                $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
                $msg = $reader.ReadToEnd()
            }
        }
        if ($msg) { Write-Host "API error body: $msg" }
        throw
    }
}

# 1. IdP One-time PIN
$idps = Invoke-Cf GET "$base/accounts/$acct/access/identity_providers"
$otp = $idps | Where-Object { $_.type -eq "onetimepin" } | Select-Object -First 1
if (-not $otp) {
    $otp = Invoke-Cf POST "$base/accounts/$acct/access/identity_providers" @{
        name = "One-time PIN"; type = "onetimepin"; config = @{}
    }
}
Write-Host "idp: $($otp.id) ($($otp.type))"

# 2. Policy reutilizável
$policies = Invoke-Cf GET "$base/accounts/$acct/access/policies"
$policy = $policies | Where-Object { $_.name -eq "Equipe CGL" } | Select-Object -First 1
$policyBody = @{
    name     = "Equipe CGL"
    decision = "allow"
    include  = @($allowedEmails | ForEach-Object { @{ email = @{ email = $_ } } })
}
if (-not $policy) {
    $policy = Invoke-Cf POST "$base/accounts/$acct/access/policies" $policyBody
} else {
    $policy = Invoke-Cf PUT "$base/accounts/$acct/access/policies/$($policy.id)" $policyBody
}
Write-Host "policy: $($policy.id) ($($policy.name))"

# 3. Aplicações /admin e /auth
$apps = Invoke-Cf GET "$base/accounts/$acct/access/apps"
foreach ($path in @("/admin", "/auth")) {
    $domain = "admin.cgldecoracoes.com.br$path"
    $app = $apps | Where-Object { $_.domain -eq $domain } | Select-Object -First 1
    $body = @{
        name                = "CGL Admin $path"
        type                = "self_hosted"
        domain              = $domain
        session_duration    = "24h"
        app_launcher_visible = $false
        allowed_idps        = @($otp.id)
        auto_redirect_to_identity = $true
        policies            = @(@{ id = $policy.id; precedence = 1 })
    }
    if (-not $app) {
        $app = Invoke-Cf POST "$base/accounts/$acct/access/apps" $body
    } else {
        $app = Invoke-Cf PUT "$base/accounts/$acct/access/apps/$($app.id)" $body
    }
    Write-Host "app: $($app.domain) -> $($app.id)"
}

