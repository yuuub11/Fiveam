# One local entry point for release builds. It builds, packs and writes
# SHA256SUMS.txt into releases\v<version>\. It pushes and uploads nothing.
#
# RUN ONLY WHEN THE USER ASKS FOR A RELEASE BUILD.
#
# Usage (one or more platforms):
#   powershell -ExecutionPolicy Bypass -File tool\release_local.ps1 -Android
#   powershell -ExecutionPolicy Bypass -File tool\release_local.ps1 -Android -WindowsArm64
#   powershell -ExecutionPolicy Bypass -File tool\release_local.ps1 -WindowsX64 -FlutterX64Path "C:\path\to\flutter-x64"
# Options: -SkipTests, -Version 1.2.3, -BuildNumber 7
param(
  [switch]$Android,
  [switch]$WindowsArm64,
  [switch]$WindowsX64,
  [switch]$SkipTests,
  [string]$Version = '',
  [int]$BuildNumber = 0,
  [switch]$AllowLowerBuildNumber,
  [string]$FlutterX64Path = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

if (-not ($Android -or $WindowsArm64 -or $WindowsX64)) {
  Write-Host 'Fiveam local release build. Choose at least one platform:'
  Write-Host '  -Android        signed arm64 APK (needs android\key.properties)'
  Write-Host '  -WindowsArm64   portable zip, built with the main (ARM64) Flutter'
  Write-Host '  -WindowsX64     portable zip (+ installer), via tool\build_windows_x64.ps1'
  Write-Host 'Options: -SkipTests  -Version 1.2.3  -BuildNumber 7  -AllowLowerBuildNumber  -FlutterX64Path <path>'
  Write-Host 'Output: releases\v<version>\ (with SHA256SUMS.txt). Nothing is uploaded.'
  exit 0
}

function Stop-Release([string]$message) {
  Write-Host ''
  Write-Host "ERROR: $message" -ForegroundColor Red
  exit 1
}

function Invoke-Checked([string]$title, [scriptblock]$command) {
  Write-Host ''
  Write-Host "==> $title" -ForegroundColor Cyan
  & $command
  if ($LASTEXITCODE -ne 0) {
    throw "$title failed (exit code $LASTEXITCODE)."
  }
}

# Version and build number: parameters, else pubspec.yaml (1.2.3+45).
$versionLine = Select-String -LiteralPath (Join-Path $root 'pubspec.yaml') `
  -Pattern '^version:\s*(\S+)' | Select-Object -First 1
if ($null -eq $versionLine) { Stop-Release 'No "version:" line in pubspec.yaml.' }
$pubParts = $versionLine.Matches[0].Groups[1].Value -split '\+', 2
if ([string]::IsNullOrWhiteSpace($Version)) { $Version = $pubParts[0] }
$Version = $Version.Trim().TrimStart('v', 'V')
if ($Version -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') {
  Stop-Release "Not a valid version: $Version (expected 1.2.3)."
}
if ($BuildNumber -le 0) {
  $BuildNumber = 1
  if ($pubParts.Count -eq 2 -and $pubParts[1] -match '^\d+$') {
    $BuildNumber = [int]$pubParts[1]
  }
}

if (-not $AllowLowerBuildNumber -and (Get-Command git -ErrorAction SilentlyContinue)) {
  $maxTagBuild = 0
  $ErrorActionPreference = 'Continue'
  $tags = & git -C $root tag -l 'staging-v*-b*' 2>$null
  $gitExit = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  if ($gitExit -eq 0 -and $tags) {
    foreach ($t in $tags) {
      if ($t -match '^staging-v[^-]+-b(\d+)$') {
        $n = [int]$Matches[1]
        if ($n -gt $maxTagBuild) { $maxTagBuild = $n }
      }
    }
  }
  if ($maxTagBuild -gt 0 -and $BuildNumber -le $maxTagBuild) {
    Stop-Release ("BuildNumber $BuildNumber is <= highest staging tag build $maxTagBuild " +
      "(would downgrade Android versionCode). Pass -BuildNumber $($maxTagBuild + 1) or -AllowLowerBuildNumber.")
  }
}

# Checks before any build: a missing file stops the run at once.
$secrets = Join-Path $root 'config\secrets.json'
if (($Android -or $WindowsArm64) -and -not (Test-Path -LiteralPath $secrets)) {
  Stop-Release 'config\secrets.json is missing (see config\secrets.example.json).'
}
if ($Android -and -not (Test-Path -LiteralPath (Join-Path $root 'android\key.properties'))) {
  Stop-Release ('android\key.properties is missing: without it the APK is not ' +
    'signed with the release key.')
}

$outDir = Join-Path $root "releases\v$Version"
$savedJavaHome = [Environment]::GetEnvironmentVariable('JAVA_HOME', 'Process')
$startDir = Get-Location
$failed = $false
try {
  Set-Location -LiteralPath $root
  New-Item -ItemType Directory -Force -Path $outDir | Out-Null

  if (-not $SkipTests) {
    Invoke-Checked 'flutter analyze' { flutter analyze --no-fatal-infos lib test tool }
    Invoke-Checked 'flutter test' { flutter test }
  }

  # Flutter sets FLUTTER_BUILD_NAME / FLUTTER_BUILD_NUMBER from --build-name
  # and --build-number (a --dart-define of them stops the build).
  if ($Android) {
    Invoke-Checked 'make_android_secrets' {
      powershell -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'make_android_secrets.ps1')
    }
    Invoke-Checked "flutter build apk ($Version+$BuildNumber)" {
      # One arm64 APK, not obfuscated (as staging.yml).
      flutter build apk --release --target-platform android-arm64 `
        "--build-name=$Version" "--build-number=$BuildNumber" `
        '--dart-define-from-file=config/secrets.android.json'
    }
    $apkDir = Join-Path $root 'build\app\outputs\flutter-apk'
    $src = Join-Path $apkDir 'app-release.apk'
    if (-not (Test-Path -LiteralPath $src)) { throw "No release APK found in $apkDir." }
    Copy-Item -LiteralPath $src -Destination (Join-Path $outDir "Fiveam-v$Version-android.apk") -Force
  }

  if ($WindowsArm64) {
    # With JAVA_HOME the jni plugin links a JVM into the build.
    Remove-Item Env:\JAVA_HOME -ErrorAction SilentlyContinue
    # The build never removes the DLL of a plugin that is gone: start clean.
    $rel = Join-Path $root 'build\windows\arm64\runner\Release'
    if (Test-Path -LiteralPath $rel) { Remove-Item -LiteralPath $rel -Recurse -Force }
    Invoke-Checked "flutter build windows arm64 ($Version+$BuildNumber)" {
      flutter build windows --release "--build-name=$Version" `
        "--build-number=$BuildNumber" '--dart-define-from-file=config/secrets.json'
    }
    [Environment]::SetEnvironmentVariable('JAVA_HOME', $savedJavaHome, 'Process')
    if (-not (Test-Path -LiteralPath (Join-Path $rel 'fiveam.exe'))) {
      throw "fiveam.exe not found in $rel."
    }
    $zip = Join-Path $outDir "Fiveam-v$Version-windows-arm64-portable.zip"
    Compress-Archive -Path (Join-Path $rel '*') -DestinationPath $zip -Force

    # Installer too, when Inno Setup is on this PC (as for x64).
    $iscc = (Get-Command iscc -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $iscc) {
      foreach ($p in @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
                       "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
                       "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe")) {
        if (Test-Path -LiteralPath $p) { $iscc = $p; break }
      }
    }
    if ($iscc) {
      Invoke-Checked 'Inno Setup (arm64)' {
        & $iscc "/DAppVersion=$Version" '/DArch=arm64' "/DOutputDir=$outDir" (Join-Path $root 'windows\installer.iss')
      }
    } else {
      Write-Host 'Inno Setup (ISCC.exe) not found: ARM64 zip only, no installer.' -ForegroundColor Yellow
    }
  }

  # Last: the x64 script runs flutter clean, which empties build\.
  if ($WindowsX64) {
    $x64Args = @('-ExecutionPolicy', 'Bypass', '-File',
      (Join-Path $PSScriptRoot 'build_windows_x64.ps1'),
      '-OutputDir', "releases\v$Version", '-Version', $Version,
      '-BuildNumber', "$BuildNumber")
    if (-not [string]::IsNullOrWhiteSpace($FlutterX64Path)) {
      $x64Args += @('-FlutterX64Path', $FlutterX64Path)
    }
    # A child process: its environment changes end with it.
    Invoke-Checked 'Windows x64 build' { powershell @x64Args }
  }

  # Checksums of the files in releases\v<version>\ (not the symbols folder),
  # in the sha256sum format, UTF-8 without BOM.
  $lines = Get-ChildItem -LiteralPath $outDir -File |
    Where-Object { $_.Name -ne 'SHA256SUMS.txt' } | Sort-Object Name |
    ForEach-Object {
      '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(), $_.Name
    }
  $sums = Join-Path $outDir 'SHA256SUMS.txt'
  [IO.File]::WriteAllText($sums, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding $false))

  Write-Host ''
  Write-Host "Done: $outDir" -ForegroundColor Green
  Get-ChildItem -LiteralPath $outDir -File | ForEach-Object { Write-Host "  $($_.Name)" }
} catch {
  $failed = $true
  Write-Host ''
  Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
} finally {
  [Environment]::SetEnvironmentVariable('JAVA_HOME', $savedJavaHome, 'Process')
  Set-Location -LiteralPath $startDir
}
if ($failed) { exit 1 }
