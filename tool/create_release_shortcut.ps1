param(
    [string]$ShortcutPath = (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Ninety Nine Seller - Update Release.lnk')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$appRoot = Split-Path -Parent $PSScriptRoot
$releaseScript = Join-Path $appRoot 'release.ps1'
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $releaseScript -PathType Leaf)) {
    throw "release.ps1 was not found: $releaseScript"
}
if (-not (Test-Path -LiteralPath $windowsPowerShell -PathType Leaf)) {
    throw "Windows PowerShell was not found: $windowsPowerShell"
}

$resolvedShortcutPath = [IO.Path]::GetFullPath($ShortcutPath)
$shortcutDirectory = Split-Path -Parent $resolvedShortcutPath
New-Item -ItemType Directory -Path $shortcutDirectory -Force | Out-Null
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($resolvedShortcutPath)
$shortcut.TargetPath = $windowsPowerShell
$shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $releaseScript + '" -PauseOnExit'
$shortcut.WorkingDirectory = $appRoot
$shortcut.Description = 'Build, sign, verify, and publish a Ninety Nine Seller update'
$shortcut.Save()

Write-Host "Release shortcut created: $resolvedShortcutPath" -ForegroundColor Green
