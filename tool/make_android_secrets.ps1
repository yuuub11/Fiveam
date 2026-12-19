# Writes config/secrets.android.json from config/secrets.json without the
# desktop OAuth client (GOOGLE_DESKTOP_CLIENT_ID / _SECRET). Android does not
# use it, and any string compiled into an APK can be read out of it.
# Prints no key values.
#
#   powershell -ExecutionPolicy Bypass -File tool\make_android_secrets.ps1
#
# Then build Android with --dart-define-from-file=config/secrets.android.json

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'config\secrets.json'
$dst = Join-Path $root 'config\secrets.android.json'

if (-not (Test-Path $src)) { throw "Missing $src (see config/secrets.example.json)." }

# The output must stay out of git.
Push-Location $root
try {
  git check-ignore -q 'config/secrets.android.json'
  if ($LASTEXITCODE -ne 0) { throw 'config/secrets.android.json is not in .gitignore.' }
} finally { Pop-Location }

$all = Get-Content $src -Raw -Encoding UTF8 | ConvertFrom-Json
$out = [ordered]@{}
foreach ($p in $all.PSObject.Properties) {
  if ($p.Name -like 'GOOGLE_DESKTOP_*') { continue }
  $out[$p.Name] = $p.Value
}
$json = $out | ConvertTo-Json
[IO.File]::WriteAllText($dst, $json, (New-Object Text.UTF8Encoding $false))
Write-Host "OK: wrote config/secrets.android.json ($($out.Count) keys, desktop client removed)"
