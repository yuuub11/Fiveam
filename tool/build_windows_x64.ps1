# Builds the Windows x64 release of Fiveam on this ARM64 PC (Prism emulation)
# and packs it into a portable zip (and an installer when Inno Setup is
# installed).
#
# RUN ONLY WHEN THE USER ASKS FOR AN x64 BUILD. Never run it after code
# edits, tests or ordinary checks.
#
# It uses a separate x64 copy of the Flutter SDK. The main ARM64 SDK and the
# system PATH stay as they are: every change below is made only in this
# PowerShell process and is undone at the end.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tool\build_windows_x64.ps1 -FlutterX64Path "C:\path\to\flutter-x64"
#   (or set FIVEAM_FLUTTER_X64 and omit -FlutterX64Path)
#   Optional: -Version 1.2.3 -BuildNumber 7 -OutputDir releases\v1.2.3
param(
  [string]$FlutterX64Path = '',
  [string]$Version = '',
  [int]$BuildNumber = 0,
  [string]$OutputDir = 'releases\windows-x64'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Stop-Build([string]$message) {
  Write-Host ''
  Write-Host "ERROR: $message" -ForegroundColor Red
  exit 1
}

# 1. The x64 SDK path: parameter, then the environment variable.
if ([string]::IsNullOrWhiteSpace($FlutterX64Path)) {
  $FlutterX64Path = $env:FIVEAM_FLUTTER_X64
}
if ([string]::IsNullOrWhiteSpace($FlutterX64Path)) {
  Stop-Build ('No x64 Flutter SDK given. Pass -FlutterX64Path "<path>" ' +
    'or set the FIVEAM_FLUTTER_X64 environment variable.')
}
$FlutterX64Path = $FlutterX64Path.Trim().Trim('"').TrimEnd('\')

# 2. Checks before any change.
$flutterBat = Join-Path $FlutterX64Path 'bin\flutter.bat'
$dartBat = Join-Path $FlutterX64Path 'bin\dart.bat'
if (-not (Test-Path -LiteralPath $flutterBat -PathType Leaf)) {
  Stop-Build "Not a Flutter SDK: $flutterBat does not exist."
}
$secrets = Join-Path $root 'config\secrets.json'
if (-not (Test-Path -LiteralPath $secrets -PathType Leaf)) {
  Stop-Build ('config\secrets.json is missing. Make it from ' +
    'config\secrets.example.json first.')
}

# Version and build number: parameters, else pubspec.yaml (1.2.3+45).
$versionLine = Select-String -LiteralPath (Join-Path $root 'pubspec.yaml') `
  -Pattern '^version:\s*(\S+)' | Select-Object -First 1
if ($null -eq $versionLine) {
  Stop-Build 'No "version:" line in pubspec.yaml.'
}
$pubParts = $versionLine.Matches[0].Groups[1].Value -split '\+', 2
if ([string]::IsNullOrWhiteSpace($Version)) { $Version = $pubParts[0] }
$Version = $Version.Trim().TrimStart('v', 'V')
if ($Version -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') {
  Stop-Build "Not a valid version: $Version (expected 1.2.3)."
}
if ($BuildNumber -le 0) {
  $BuildNumber = 1
  if ($pubParts.Count -eq 2 -and $pubParts[1] -match '^\d+$') {
    $BuildNumber = [int]$pubParts[1]
  }
}

if ([IO.Path]::IsPathRooted($OutputDir)) {
  $outFull = $OutputDir
} else {
  $outFull = Join-Path $root $OutputDir
}
$outFull = [IO.Path]::GetFullPath($outFull)

# Inno Setup is optional here: without it only the zip is made.
$iscc = (Get-Command iscc -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $iscc) {
  foreach ($p in @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
                   "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
                   "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe")) {
    if (Test-Path -LiteralPath $p) { $iscc = $p; break }
  }
}

# 3. Process-only environment, saved first so the finally block puts it back
# (also when the script is dot-sourced or fails half-way).
$names = 'PROCESSOR_ARCHITECTURE', 'PROCESSOR_ARCHITEW6432', 'PATH', 'JAVA_HOME'
$saved = @{}
foreach ($n in $names) {
  $saved[$n] = [Environment]::GetEnvironmentVariable($n, 'Process')
}
$startDir = Get-Location

function Invoke-Checked([string]$title, [scriptblock]$command) {
  Write-Host ''
  Write-Host "==> $title" -ForegroundColor Cyan
  & $command
  if ($LASTEXITCODE -ne 0) {
    throw "$title failed (exit code $LASTEXITCODE)."
  }
}

$failed = $false
try {
  $env:PROCESSOR_ARCHITECTURE = 'AMD64'
  $env:PROCESSOR_ARCHITEW6432 = 'AMD64'
  $env:PATH = "$FlutterX64Path\bin;$($saved.PATH)"
  # With JAVA_HOME the jni plugin links a JVM into the build.
  Remove-Item Env:\JAVA_HOME -ErrorAction SilentlyContinue
  Set-Location -LiteralPath $root

  # 4. The Dart of this SDK must be the x64 one.
  Write-Host '==> dart --version' -ForegroundColor Cyan
  # Windows PowerShell turns redirected stderr lines into errors, which
  # 'Stop' would throw: read them with 'Continue'.
  $ErrorActionPreference = 'Continue'
  $dartVersion = (& $dartBat --version 2>&1 | Out-String).Trim()
  $dartExit = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  if ($dartExit -ne 0) { throw "dart --version failed (exit code $dartExit)." }
  Write-Host $dartVersion
  if ($dartVersion -notmatch 'windows_x64') {
    throw ('This Flutter SDK runs an ARM64 Dart, not windows_x64. Delete ' +
      "$FlutterX64Path\bin\cache\engine-dart-sdk.stamp (in the x64 copy " +
      'only) and run this script again.')
  }

  # 5. Build. Flutter sets FLUTTER_BUILD_NAME / FLUTTER_BUILD_NUMBER from
  # --build-name / --build-number (a --dart-define of them stops the build).
  Invoke-Checked 'flutter precache --windows' { & $flutterBat precache --windows }
  Invoke-Checked 'flutter clean' { & $flutterBat clean }
  Invoke-Checked 'flutter pub get' { & $flutterBat pub get }
  Invoke-Checked "flutter build windows --release ($Version+$BuildNumber)" {
    & $flutterBat build windows --release "--build-name=$Version" `
      "--build-number=$BuildNumber" '--dart-define-from-file=config/secrets.json'
  }

  # 6. Check the output and pack it.
  $release = Join-Path $root 'build\windows\x64\runner\Release'
  $exe = Join-Path $release 'fiveam.exe'
  if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw "The build ended, but $exe does not exist."
  }
  New-Item -ItemType Directory -Force -Path $outFull | Out-Null
  $zip = Join-Path $outFull "Fiveam-v$Version-windows-x64-portable.zip"
  Write-Host ''
  Write-Host "==> Packing $zip" -ForegroundColor Cyan
  # The folder contents (fiveam.exe, every .dll and data\) at the zip root.
  Compress-Archive -Path (Join-Path $release '*') -DestinationPath $zip -Force

  $setup = $null
  if ($iscc) {
    Invoke-Checked 'Inno Setup' {
      & $iscc "/DAppVersion=$Version" '/DArch=x64' "/DOutputDir=$outFull" (Join-Path $root 'windows\installer.iss')
    }
    $setup = Join-Path $outFull "Fiveam-v$Version-windows-x64-setup.exe"
  } else {
    Write-Host ''
    Write-Host 'Inno Setup (ISCC.exe) not found: no installer, the zip only.' -ForegroundColor Yellow
  }

  Write-Host ''
  Write-Host 'Done.' -ForegroundColor Green
  Write-Host "EXE:   $exe"
  Write-Host "ZIP:   $zip"
  if ($setup) { Write-Host "SETUP: $setup" }
} catch {
  $failed = $true
  Write-Host ''
  Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
} finally {
  # 7. Put the environment back: ARM64 work in this window stays as before.
  foreach ($n in $names) {
    [Environment]::SetEnvironmentVariable($n, $saved[$n], 'Process')
  }
  Set-Location -LiteralPath $startDir
}
if ($failed) { exit 1 }
