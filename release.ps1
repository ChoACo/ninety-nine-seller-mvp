param(
    [string]$Version,
    [int]$Build = 0,
    [string]$ReleaseNotes,
    [switch]$Mandatory,
    [switch]$SkipTests,
    [switch]$SkipUpload,
    [string]$ConfigPath,
    [switch]$PauseOnExit
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$appRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$publishScript = Join-Path $appRoot 'tool\publish_dropbox_update.ps1'
$forward = @{}
foreach ($name in @('Version', 'Build', 'ReleaseNotes', 'Mandatory', 'SkipTests', 'SkipUpload', 'ConfigPath')) {
    if ($PSBoundParameters.ContainsKey($name)) {
        $forward[$name] = $PSBoundParameters[$name]
    }
}

$failure = $null
try {
    & $publishScript @forward
}
catch {
    $failure = $_
    Write-Host ''
    Write-Host 'Release failed.' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Yellow
}

if ($PauseOnExit) {
    Write-Host ''
    Read-Host 'Press Enter to close this window' | Out-Null
}
if ($null -ne $failure) {
    exit 1
}
