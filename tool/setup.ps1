# Prepares a fresh clone: dependencies + generated code. Safe to run again.
# Usage: powershell -ExecutionPolicy Bypass -File tool\setup.ps1
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter is not in your PATH: https://docs.flutter.dev/get-started'
}

flutter pub get
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
dart run build_runner build --delete-conflicting-outputs
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host ''
Write-Host 'Ready. Run on a device:  flutter run' -ForegroundColor Green
Write-Host 'Build the APKs:          flutter build apk --split-per-abi --release' -ForegroundColor Green
Write-Host 'With your own keys:      see lib/.env.example' -ForegroundColor Green
Write-Host 'When YouTube changes:    tool\update.ps1 -Install' -ForegroundColor Green
