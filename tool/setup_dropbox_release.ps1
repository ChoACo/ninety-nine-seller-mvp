param(
    [string]$AppKey,
    [string]$DropboxRoot = '/NinetyNineSellerUpdates',
    [string]$RedirectUri = 'http://localhost:53682/oauth/callback/',
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'release_config.local.json'),
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'dropbox_release_common.ps1')

$appRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    throw 'Create tool\release_config.local.json from release_config.local.example.json and fill codeSigning/updateSigning before Dropbox setup.'
}
$existingConfig = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not ($existingConfig.PSObject.Properties.Name -contains 'codeSigning') -or
    -not ($existingConfig.PSObject.Properties.Name -contains 'updateSigning')) {
    throw 'codeSigning and updateSigning must be configured before Dropbox setup.'
}
$codeSigning = $existingConfig.codeSigning
$updateSigning = $existingConfig.updateSigning
foreach ($name in @('keyId', 'privateKeyPath', 'publicKey')) {
    if (-not ($updateSigning.PSObject.Properties.Name -contains $name) -or
        [string]::IsNullOrWhiteSpace([string]$updateSigning.$name)) {
        throw "updateSigning.$name must be configured before Dropbox setup."
    }
}
$configDirectory = Split-Path -Parent ([IO.Path]::GetFullPath($ConfigPath))
$updatePrivateKeyPath = if ([IO.Path]::IsPathRooted([string]$updateSigning.privateKeyPath)) {
    [IO.Path]::GetFullPath([string]$updateSigning.privateKeyPath)
}
else {
    [IO.Path]::GetFullPath((Join-Path $configDirectory ([string]$updateSigning.privateKeyPath)))
}
if (-not (Test-Path -LiteralPath $updatePrivateKeyPath -PathType Leaf)) {
    throw "The Ed25519 update-signing private key was not found: $updatePrivateKeyPath"
}

function ConvertTo-Base64Url {
    param([Parameter(Mandatory = $true)][byte[]]$Bytes)

    return [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function New-RandomBase64Url {
    param([ValidateRange(16, 96)][int]$ByteCount = 32)

    $bytes = New-Object byte[] $ByteCount
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
    }
    finally {
        $generator.Dispose()
    }
    return ConvertTo-Base64Url -Bytes $bytes
}

function Get-QueryParameter {
    param(
        [Parameter(Mandatory = $true)][Uri]$Uri,
        [Parameter(Mandatory = $true)][string]$Name
    )

    foreach ($part in $Uri.Query.TrimStart('?') -split '&') {
        if ([string]::IsNullOrWhiteSpace($part)) { continue }
        $pieces = $part -split '=', 2
        $key = [Uri]::UnescapeDataString($pieces[0].Replace('+', ' '))
        if ($key -ne $Name) { continue }
        if ($pieces.Count -lt 2) { return '' }
        return [Uri]::UnescapeDataString($pieces[1].Replace('+', ' '))
    }
    return ''
}

Write-Host ''
Write-Host 'Ninety Nine Seller Dropbox 배포 연결' -ForegroundColor Cyan
Write-Host 'PKCE 방식으로 연결하므로 App secret을 입력하거나 저장하지 않습니다.'
Write-Host ''

if ([string]::IsNullOrWhiteSpace($AppKey)) {
    $AppKey = [string](Read-Host 'Dropbox App key')
}
$AppKey = $AppKey.Trim()
if ([string]::IsNullOrWhiteSpace($AppKey)) {
    throw 'Dropbox App key가 비어 있습니다.'
}

$redirect = [Uri]$RedirectUri
if ($redirect.Scheme -ne 'http' -or
    $redirect.Host -ne 'localhost' -or
    $redirect.Port -lt 1024 -or
    -not $redirect.AbsolutePath.EndsWith('/')) {
    throw 'RedirectUri는 http://localhost:53682/oauth/callback/ 같은 로컬 주소여야 합니다.'
}
Assert-SafeDropboxRoot -DropboxRoot $DropboxRoot

$codeVerifier = New-RandomBase64Url -ByteCount 64
$state = New-RandomBase64Url -ByteCount 32
$sha256 = [Security.Cryptography.SHA256]::Create()
try {
    $challengeBytes = $sha256.ComputeHash([Text.Encoding]::ASCII.GetBytes($codeVerifier))
}
finally {
    $sha256.Dispose()
}
$codeChallenge = ConvertTo-Base64Url -Bytes $challengeBytes

$authorizationUrl = 'https://www.dropbox.com/oauth2/authorize' +
    '?client_id=' + [Uri]::EscapeDataString($AppKey) +
    '&response_type=code' +
    '&token_access_type=offline' +
    '&code_challenge_method=S256' +
    '&code_challenge=' + [Uri]::EscapeDataString($codeChallenge) +
    '&redirect_uri=' + [Uri]::EscapeDataString($RedirectUri) +
    '&state=' + [Uri]::EscapeDataString($state)

$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $redirect.Port)
$client = $null
$stream = $null
$reader = $null
$authorizationCode = ''
try {
    $listener.Start()
    if ($NoBrowser) {
        Write-Host "AUTHORIZATION_URL=$authorizationUrl"
    }
    else {
        Start-Process $authorizationUrl
    }

    Write-Host 'Dropbox 브라우저 승인을 기다립니다...' -ForegroundColor Yellow
    $acceptTask = $listener.AcceptTcpClientAsync()
    if (-not $acceptTask.Wait([TimeSpan]::FromMinutes(10))) {
        throw 'Dropbox 승인 대기 시간이 초과되었습니다.'
    }
    $client = $acceptTask.Result
    $stream = $client.GetStream()
    $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::ASCII, $false, 4096, $true)
    $requestLine = $reader.ReadLine()
    while ($true) {
        $headerLine = $reader.ReadLine()
        if ($null -eq $headerLine -or $headerLine.Length -eq 0) { break }
    }
    if ($requestLine -notmatch '^GET\s+(\S+)\s+HTTP/') {
        throw 'Dropbox OAuth 콜백 요청을 읽지 못했습니다.'
    }

    $callbackUri = [Uri]('http://localhost' + $Matches[1])
    $receivedState = Get-QueryParameter -Uri $callbackUri -Name 'state'
    $authorizationCode = Get-QueryParameter -Uri $callbackUri -Name 'code'
    $oauthError = Get-QueryParameter -Uri $callbackUri -Name 'error_description'
    if (-not [string]::IsNullOrWhiteSpace($oauthError)) {
        throw "Dropbox 승인이 거부되었습니다: $oauthError"
    }
    if ($receivedState -ne $state) {
        throw 'Dropbox OAuth state 검증에 실패했습니다.'
    }
    if ([string]::IsNullOrWhiteSpace($authorizationCode)) {
        throw 'Dropbox authorization code를 받지 못했습니다.'
    }

    $responseBody = '<!doctype html><meta charset="utf-8"><title>연결 완료</title>' +
        '<h1>Dropbox 연결이 승인되었습니다.</h1><p>이 탭을 닫아도 됩니다.</p>'
    $responseBytes = [Text.Encoding]::UTF8.GetBytes($responseBody)
    $responseHeader = "HTTP/1.1 200 OK`r`nContent-Type: text/html; charset=utf-8`r`n" +
        "Content-Length: $($responseBytes.Length)`r`nConnection: close`r`n`r`n"
    $headerBytes = [Text.Encoding]::ASCII.GetBytes($responseHeader)
    $stream.Write($headerBytes, 0, $headerBytes.Length)
    $stream.Write($responseBytes, 0, $responseBytes.Length)
    $stream.Flush()
}
finally {
    if ($null -ne $reader) { $reader.Dispose() }
    if ($null -ne $stream) { $stream.Dispose() }
    if ($null -ne $client) { $client.Dispose() }
    $listener.Stop()
}

try {
    $tokenResponse = Invoke-RestMethod `
        -Method Post `
        -Uri 'https://api.dropboxapi.com/oauth2/token' `
        -ContentType 'application/x-www-form-urlencoded' `
        -Body @{
            code = $authorizationCode
            grant_type = 'authorization_code'
            client_id = $AppKey
            redirect_uri = $RedirectUri
            code_verifier = $codeVerifier
        }
}
finally {
    $codeVerifier = $null
    $authorizationCode = $null
}
if ([string]::IsNullOrWhiteSpace([string]$tokenResponse.refresh_token)) {
    throw 'Dropbox refresh token을 받지 못했습니다. offline 권한으로 다시 승인해 주세요.'
}
if ([string]::IsNullOrWhiteSpace([string]$tokenResponse.access_token)) {
    throw 'Dropbox access token을 받지 못했습니다.'
}

$refreshTokenSecure = ConvertTo-SecureString `
    -String ([string]$tokenResponse.refresh_token) `
    -AsPlainText `
    -Force
$refreshTokenProtected = ConvertTo-ProtectedText -SecureValue $refreshTokenSecure
$manifestPath = "$DropboxRoot/latest.json"

$temporaryManifest = Join-Path `
    ([IO.Path]::GetTempPath()) `
    ('ninety_nine_latest_' + [Guid]::NewGuid().ToString('N') + '.json')
$temporaryPayload = Join-Path `
    ([IO.Path]::GetTempPath()) `
    ('ninety_nine_payload_' + [Guid]::NewGuid().ToString('N') + '.json')
try {
    Write-Utf8JsonFile -Path $temporaryPayload -Value ([ordered]@{ enabled = $false })
    $dartCommand = Get-Command dart.bat -ErrorAction SilentlyContinue
    if ($null -eq $dartCommand) {
        throw 'dart.bat was not found. Install Flutter and add its bin directory to PATH.'
    }
    Push-Location $appRoot
    try {
        Invoke-CheckedCommand `
            -FilePath ([string]$dartCommand.Source) `
            -Arguments @(
                'run',
                'tool/update_manifest_signing.dart',
                'sign',
                '--private-key', $updatePrivateKeyPath,
                '--payload', $temporaryPayload,
                '--output', $temporaryManifest
            ) `
            -FailureMessage 'Failed to sign the initial disabled update manifest.'
        Invoke-CheckedCommand `
            -FilePath ([string]$dartCommand.Source) `
            -Arguments @(
                'run',
                'tool/update_manifest_signing.dart',
                'verify',
                '--manifest', $temporaryManifest,
                '--key-id', ([string]$updateSigning.keyId),
                '--public-key', ([string]$updateSigning.publicKey)
            ) `
            -FailureMessage 'The configured Ed25519 public key does not verify the initial manifest.'
    }
    finally {
        Pop-Location
    }
    Send-DropboxFile `
        -AccessToken ([string]$tokenResponse.access_token) `
        -SourcePath $temporaryManifest `
        -DropboxPath $manifestPath | Out-Null
    $manifestSharedUrl = Get-DropboxSharedLink `
        -AccessToken ([string]$tokenResponse.access_token) `
        -DropboxPath $manifestPath
    $manifestPublicUrl = ConvertTo-DropboxDirectDownloadUrl -SharedUrl $manifestSharedUrl
}
finally {
    if (Test-Path -LiteralPath $temporaryManifest) {
        Remove-Item -LiteralPath $temporaryManifest -Force
    }
    if (Test-Path -LiteralPath $temporaryPayload) {
        Remove-Item -LiteralPath $temporaryPayload -Force
    }
}

$configDirectory = Split-Path -Parent $ConfigPath
if (-not (Test-Path -LiteralPath $configDirectory)) {
    New-Item -ItemType Directory -Path $configDirectory -Force | Out-Null
}
$config = [ordered]@{
    authMode = 'pkce'
    appKey = $AppKey
    refreshTokenProtected = $refreshTokenProtected
    dropboxRoot = $DropboxRoot
    manifestPath = $manifestPath
    manifestPublicUrl = $manifestPublicUrl
    codeSigning = $codeSigning
    updateSigning = $updateSigning
    lastVersion = '0.1.0'
    lastBuild = 1
}
if ($existingConfig.PSObject.Properties.Name -contains 'directOpenAi') {
    $config.directOpenAi = $existingConfig.directOpenAi
}
Write-Utf8JsonFile -Path $ConfigPath -Value $config

Write-Host ''
Write-Host 'Dropbox 배포 연결이 완료되었습니다.' -ForegroundColor Green
Write-Host "설정 파일: $ConfigPath"
Write-Host 'Refresh token은 현재 Windows 사용자 계정의 DPAPI로 암호화했습니다.'
Write-Host '이제 프로젝트 루트의 release.ps1을 실행하면 새 버전을 배포할 수 있습니다.'
