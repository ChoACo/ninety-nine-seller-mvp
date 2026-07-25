param([switch]$NoLaunch)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$installerPath = Join-Path $PSScriptRoot 'dist\installer\NinetyNineSellerSetup.exe'

if (-not (Test-Path -LiteralPath $installerPath -PathType Leaf)) {
    throw "설치 프로그램을 찾지 못했습니다: $installerPath"
}

$expectedHashPath = Join-Path $PSScriptRoot 'dist\installer\NinetyNineSellerSetup.sha256'
if (Test-Path -LiteralPath $expectedHashPath -PathType Leaf) {
    $expectedHash = (Get-Content -Raw -LiteralPath $expectedHashPath).Trim().ToUpperInvariant()
    $actualHash = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actualHash -ne $expectedHash) {
        throw '설치 파일 SHA-256 검증에 실패했습니다.'
    }
}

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
