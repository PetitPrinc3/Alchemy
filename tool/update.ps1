# When YouTube changes and something stops working: takes the latest versions of
# the two libraries that follow it, and builds the app with them.
#
#   powershell -ExecutionPolicy Bypass -File tool\update.ps1            build only
#   powershell -ExecutionPolicy Bypass -File tool\update.ps1 -Install   then install it on the connected phone
#
# If a new version does not fit, the previous one comes back.
param([switch]$Install)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

$Properties = Join-Path (Get-Location) 'android\gradle.properties'
$Apks = 'build\app\outputs\flutter-apk'

foreach ($tool in 'flutter', 'git') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "$tool is not in your PATH" }
}

function Get-Current($name) {
    $line = [IO.File]::ReadAllLines($Properties) | Where-Object { $_.StartsWith("$name=") } | Select-Object -First 1
    $line.Substring($name.Length + 1).Trim()
}

function Get-Latest($repository) {
    $numbers = git ls-remote --tags --refs $repository |
        ForEach-Object { ($_ -split 'refs/tags/')[-1] } |
        Where-Object { $_ -match '^v?\d+\.\d+\.\d+$' } |
        ForEach-Object { [version]$_.TrimStart('v') } |
        Sort-Object
    if (-not $numbers) { throw 'GitHub does not answer: try again later. Nothing was changed.' }
    'v' + @($numbers)[-1].ToString()
}

function Set-Versions($audio, $pages) {
    $text = [IO.File]::ReadAllText($Properties)
    $text = $text -replace '(?m)^newPipeExtractorVersion=[^\r\n]*', "newPipeExtractorVersion=$audio"
    $text = $text -replace '(?m)^innerTubeXVersion=[^\r\n]*', "innerTubeXVersion=$pages"
    # Without the invisible mark that Set-Content adds, which Gradle would read
    [IO.File]::WriteAllText($Properties, $text)
}

function Invoke-Build {
    $options = @('build', 'apk', '--release', '--split-per-abi')
    if (Test-Path 'lib\.env') { $options += '--dart-define-from-file=lib/.env' }
    & flutter @options | Out-Host
    $LASTEXITCODE -eq 0
}

$oldAudio = Get-Current 'newPipeExtractorVersion'
$oldPages = Get-Current 'innerTubeXVersion'
$newAudio = Get-Latest 'https://github.com/TeamNewPipe/NewPipeExtractor.git'
$newPages = Get-Latest 'https://github.com/MetrolistGroup/innertubex.git'

Write-Host "NewPipe Extractor (audio):  $oldAudio -> $newAudio"
Write-Host "InnerTubeX (search, pages): $oldPages -> $newPages"

# Both at once, then one at a time: one of them is better than nothing
$tries = @(, @($newAudio, $newPages))
if ($oldAudio -eq $newAudio -and $oldPages -eq $newPages) {
    Write-Host 'Both are already the latest: building with them.'
} elseif ($oldAudio -ne $newAudio -and $oldPages -ne $newPages) {
    $tries += , @($newAudio, $oldPages)
    $tries += , @($oldAudio, $newPages)
}

$isDone = $false
foreach ($versions in $tries) {
    Write-Host ''
    Write-Host "== Building with NewPipe Extractor $($versions[0]) and InnerTubeX $($versions[1])" -ForegroundColor Cyan
    Set-Versions $versions[0] $versions[1]
    if (Invoke-Build) { $isDone = $true; break }
}

Write-Host ''
if (-not $isDone) {
    Set-Versions $oldAudio $oldPages
    Write-Host "The build failed: $oldAudio and $oldPages are back in android\gradle.properties." -ForegroundColor Yellow
    Write-Host 'The code of the app has to be adapted: the first error above says where.' -ForegroundColor Yellow
    exit 1
}

Write-Host "Done: the APKs are in $Apks (app-arm64-v8a-release.apk for almost every phone)." -ForegroundColor Green
if ($Install) {
    $adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
    if (-not $adb) { $adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe' }
    & $adb install -r (Join-Path $Apks 'app-arm64-v8a-release.apk')
    exit $LASTEXITCODE
}
