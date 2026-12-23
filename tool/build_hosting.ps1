# Builds the PUBLIC web version for Firebase Hosting.
#
# A web build ships every constant from lib/config/local_secrets.dart inside
# main.dart.js, where anyone can read it. For the public build this script
# temporarily:
#   - replaces the Gemini key with kWebHostingAiApiKey (a key in its own
#     free-tier Google Cloud project, so abuse cannot touch the APK's quota
#     and costs nothing; Gemini keys cannot be restricted to a website),
#   - blanks the Groq key and the invitation-mailer URL/secret, which must
#     never be public.
# The original file is always restored, even if the build fails, and the
# output is checked so that none of the private secrets ended up in it.
#
# Usage (from homeguard_ai):  powershell -File tool\build_hosting.ps1
# Then deploy:                firebase deploy --only hosting

$ErrorActionPreference = 'Stop'
$secrets = Join-Path $PSScriptRoot '..\lib\config\local_secrets.dart'
$backup  = "$secrets.bak_hosting"

function Get-Const($text, $name) {
    $m = [regex]::Match($text, "const String $name\s*=\s*(?s:'([^']*)');")
    if ($m.Success) { $m.Groups[1].Value } else { '' }
}

$original = Get-Content $secrets -Raw -Encoding UTF8
$webKey = Get-Const $original 'kWebHostingAiApiKey'
if (-not $webKey) { throw 'kWebHostingAiApiKey is empty in local_secrets.dart -- add the web hosting key first.' }
$private = @{
    'phone Gemini key' = Get-Const $original 'kBuiltInAiApiKey'
    'Groq key'         = Get-Const $original 'kGroqApiKey'
    'mailer URL'       = Get-Const $original 'kInviteMailerUrl'
    'mailer secret'    = Get-Const $original 'kInviteMailerSecret'
}

Copy-Item $secrets $backup -Force
try {
    $text = $original
    $text = $text -replace "(const String kBuiltInAiApiKey\s*=\s*)'[^']*';", "`$1'$webKey';"
    $text = $text -replace "(const String kBuiltInAiProvider\s*=\s*)'[^']*';", "`$1'gemini';"
    $text = $text -replace "(const String kGroqApiKey\s*=\s*)'[^']*';", "`$1'';"
    $text = $text -replace "(const String kInviteMailerUrl\s*=\s*)(?s:'[^']*');", "`$1'';"
    $text = $text -replace "(const String kInviteMailerSecret\s*=\s*)'[^']*';", "`$1'';"
    [IO.File]::WriteAllText((Resolve-Path $secrets), $text, (New-Object Text.UTF8Encoding $false))

    Push-Location (Join-Path $PSScriptRoot '..')
    try { flutter build web --release; if ($LASTEXITCODE -ne 0) { throw 'flutter build web failed' } }
    finally { Pop-Location }
}
finally {
    Move-Item $backup $secrets -Force
}

# Safety check on the output.
$js = Get-Content (Join-Path $PSScriptRoot '..\build\web\main.dart.js') -Raw
$leaks = @($private.Keys | Where-Object { $private[$_].Length -ge 8 -and $js.Contains($private[$_]) })
if ($leaks.Count) { throw ('Public build contains: ' + ($leaks -join ', ') + ' -- do NOT deploy.') }
if (-not $js.Contains($webKey)) { Write-Warning 'Web hosting key not found in the build; AI will use the offline fallback.' }
Write-Host 'Public web build ready in build\web: only the web-hosting Gemini key is included.'
