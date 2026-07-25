param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'release_config.local.json'),
    [string]$SigningDirectory = (Join-Path $env:LOCALAPPDATA 'NinetyNineSeller\release-signing'),
    [string]$KeyId = ('release-' + (Get-Date -Format 'yyyy-MM')),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'dropbox_release_common.ps1')

if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    throw "Release config was not found: $ConfigPath"
}
$appRoot = Split-Path -Parent $PSScriptRoot
$resolvedSigningDirectory = [IO.Path]::GetFullPath($SigningDirectory)
$privateUpdateKey = Join-Path $resolvedSigningDirectory 'update-signing-key.local.json'
$publicUpdateKey = Join-Path $resolvedSigningDirectory 'update-signing-public.json'
$passwordBackup = Join-Path $resolvedSigningDirectory 'pfx-backup-password.dpapi.local.json'

if (-not $Force) {
    $existing = @(
        @(
            'release_trust_bundle.json',
            'NinetyNineInternalRootCA.private.pfx',
            'NinetyNineSellerCodeSigning.private.pfx',
            'update-signing-key.local.json',
            'update-signing-public.json'
        ) | ForEach-Object { Join-Path $resolvedSigningDirectory $_ } |
            Where-Object { Test-Path -LiteralPath $_ }
    )
    if ($existing.Count -gt 0) {
        throw "Release security already exists. Rotation requires an explicit reviewed -Force run: $($existing -join ', ')"
    }
}
New-Item -ItemType Directory -Path $resolvedSigningDirectory -Force | Out-Null

$randomBytes = New-Object byte[] 32
$generator = [Security.Cryptography.RandomNumberGenerator]::Create()
$plainPassword = $null
$securePassword = $null
try {
    $generator.GetBytes($randomBytes)
    $plainPassword = [Convert]::ToBase64String($randomBytes)
    $securePassword = ConvertTo-SecureString -String $plainPassword -AsPlainText -Force
    Write-Utf8JsonFile -Path $passwordBackup -Value ([ordered]@{
        schema = 1
        protection = 'windows-dpapi-current-user'
        protectedPassword = ConvertTo-ProtectedText -SecureValue $securePassword
        createdAtUtc = [DateTime]::UtcNow.ToString('o')
    })
    & (Join-Path $PSScriptRoot 'create_internal_signing_certificate.ps1') `
        -OutputDirectory $resolvedSigningDirectory `
        -PfxPassword $securePassword `
        -Force:$Force
}
finally {
    $plainPassword = $null
    $securePassword = $null
    [Array]::Clear($randomBytes, 0, $randomBytes.Length)
    $generator.Dispose()
}

$dart = Get-Command dart.bat -ErrorAction SilentlyContinue
if ($null -eq $dart) {
    throw 'dart.bat was not found. Install Flutter and add its bin directory to PATH.'
}
Push-Location $appRoot
try {
    & ([string]$dart.Source) @(
        'run',
        'tool/update_manifest_signing.dart',
        'generate-key',
        '--key-id', $KeyId,
        '--private-key', $privateUpdateKey,
        '--public-key', $publicUpdateKey
    )
    if ($LASTEXITCODE -ne 0) {
        throw "Ed25519 key generation failed with exit code $LASTEXITCODE."
    }
}
finally {
    Pop-Location
}

$bundle = Get-Content `
    -LiteralPath (Join-Path $resolvedSigningDirectory 'release_trust_bundle.json') `
    -Raw `
    -Encoding UTF8 | ConvertFrom-Json
$publicUpdate = Get-Content -LiteralPath $publicUpdateKey -Raw -Encoding UTF8 |
    ConvertFrom-Json
$config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$codeSigning = [pscustomobject][ordered]@{
    certificateThumbprint = [string]$bundle.publisherCertificateThumbprint
    certificateSha256 = [string]$bundle.publisherCertificateSha256
    publisher = [string]$bundle.publisherSubject
    timestampUrl = 'http://timestamp.digicert.com'
    signToolPath = ''
}
$updateSigning = [pscustomobject][ordered]@{
    keyId = [string]$publicUpdate.keyId
    privateKeyPath = $privateUpdateKey
    publicKey = [string]$publicUpdate.publicKey
}
foreach ($entry in @(
    @{ Name = 'codeSigning'; Value = $codeSigning },
    @{ Name = 'updateSigning'; Value = $updateSigning }
)) {
    if ($config.PSObject.Properties.Name -contains $entry.Name) {
        $config.PSObject.Properties[$entry.Name].Value = $entry.Value
    }
    else {
        $config | Add-Member -NotePropertyName $entry.Name -NotePropertyValue $entry.Value
    }
}
Write-Utf8JsonFile -Path $ConfigPath -Value $config

& (Join-Path $PSScriptRoot 'create_release_shortcut.ps1')

Write-Host ''
Write-Host '릴리스 보안 초기화를 완료했습니다.' -ForegroundColor Green
Write-Host "공개 직원 신뢰 파일: $resolvedSigningDirectory"
Write-Host "로컬 릴리스 설정: $ConfigPath"
Write-Host "DPAPI 보호 PFX 백업 암호: $passwordBackup"
Write-Host '직원 PC에는 두 .cer와 release_trust_bundle.json만 전달하세요.'
