param(
    [switch]$NoLaunch,
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'tool\release_config.local.json')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$appRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$installerPath = Join-Path $appRoot 'dist\installer\NinetyNineSellerSetup.exe'
. (Join-Path $appRoot 'tool\release_signing_common.ps1')

if (-not (Test-Path -LiteralPath $installerPath -PathType Leaf)) {
    throw "설치 프로그램을 찾지 못했습니다: $installerPath"
}
if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    throw "Release configuration was not found: $ConfigPath"
}
$config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not ($config.PSObject.Properties.Name -contains 'codeSigning')) {
    throw 'codeSigning is missing from release_config.local.json.'
}
$signing = $config.codeSigning
foreach ($name in @('publisher', 'certificateSha256')) {
    if (-not ($signing.PSObject.Properties.Name -contains $name) -or
        [string]::IsNullOrWhiteSpace([string]$signing.$name)) {
        throw "codeSigning.$name is required in release_config.local.json."
    }
}
Assert-AuthenticodeReleaseSignature `
    -FilePath $installerPath `
    -ExpectedPublisher ([string]$signing.publisher) `
    -ExpectedCertificateSha256 ([string]$signing.certificateSha256) | Out-Null
Unblock-File -LiteralPath $installerPath

Write-Host 'Ninety Nine Seller 설치 프로그램을 실행합니다.'
$process = if ($NoLaunch) {
    Start-Process `
        -FilePath $installerPath `
        -ArgumentList @('/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-') `
        -Wait `
        -PassThru
}
else {
    Start-Process -FilePath $installerPath -Wait -PassThru
}
if ($process.ExitCode -ne 0) {
    throw "설치 프로그램이 오류 코드 $($process.ExitCode)로 종료되었습니다."
}
Write-Host '설치가 완료되었습니다.' -ForegroundColor Green
