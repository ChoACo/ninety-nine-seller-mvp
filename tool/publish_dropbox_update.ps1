[CmdletBinding()]
param(
    [string]$Version,
    [int]$Build = 0,
    [string]$ReleaseNotes,
    [switch]$Mandatory,
    [switch]$SkipTests,
    [switch]$SkipUpload,
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'release_config.local.json'),
    [string]$ManifestUrl,
    [string]$UpdateKeyId,
    [string]$UpdatePublicKey,
    [string]$UpdatePrivateKeyPath,
    [string]$DropboxAppKey,
    [string]$DropboxRefreshToken,
    [string]$DropboxRoot
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'dropbox_release_common.ps1')

function First-Value {
    param([string]$Explicit, $ConfigValue, [string]$Name)
    if (-not [string]::IsNullOrWhiteSpace($Explicit)) {
        return $Explicit.Trim()
    }
    if ($null -ne $ConfigValue -and -not [string]::IsNullOrWhiteSpace([string]$ConfigValue)) {
        return ([string]$ConfigValue).Trim()
    }
    throw "$Name 값이 필요합니다."
}

function Resolve-InnoCompiler {
    $candidates = @(
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }
    throw 'Inno Setup 6 ISCC.exe를 찾지 못했습니다.'
}

$appRoot = Split-Path -Parent $PSScriptRoot
$config = if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    Get-Content -Raw -LiteralPath $ConfigPath -Encoding UTF8 | ConvertFrom-Json
}
else {
    $null
}
$configUpdateSigning = if ($null -ne $config -and $config.PSObject.Properties.Name -contains 'updateSigning') {
    $config.updateSigning
}
else {
    $null
}
$configManifestUrl = if ($null -ne $config) { $config.manifestPublicUrl } else { $null }
$configAppKey = if ($null -ne $config) { $config.appKey } else { $null }
$configDropboxRoot = if ($null -ne $config) { $config.dropboxRoot } else { $null }
$configUpdateKeyId = if ($null -ne $configUpdateSigning) { $configUpdateSigning.keyId } else { $null }
$configUpdatePublicKey = if ($null -ne $configUpdateSigning) { $configUpdateSigning.publicKey } else { $null }
$configUpdatePrivateKeyPath = if ($null -ne $configUpdateSigning) {
    $configUpdateSigning.privateKeyPath
}
else {
    $null
}

$ManifestUrl = First-Value $ManifestUrl $configManifestUrl 'ManifestUrl'
$UpdateKeyId = First-Value $UpdateKeyId $configUpdateKeyId 'UpdateKeyId'
$UpdatePublicKey = First-Value $UpdatePublicKey $configUpdatePublicKey 'UpdatePublicKey'
$UpdatePrivateKeyPath = First-Value `
    $UpdatePrivateKeyPath `
    $configUpdatePrivateKeyPath `
    'UpdatePrivateKeyPath'
$DropboxAppKey = First-Value $DropboxAppKey $configAppKey 'DropboxAppKey'
$DropboxRoot = First-Value $DropboxRoot $configDropboxRoot 'DropboxRoot'
Assert-SafeDropboxRoot -DropboxRoot $DropboxRoot

if (-not [IO.Path]::IsPathRooted($UpdatePrivateKeyPath)) {
    $UpdatePrivateKeyPath = [IO.Path]::GetFullPath(
        (Join-Path (Split-Path -Parent $ConfigPath) $UpdatePrivateKeyPath)
    )
}
if (-not (Test-Path -LiteralPath $UpdatePrivateKeyPath -PathType Leaf)) {
    throw "업데이트 서명 개인 키를 찾지 못했습니다: $UpdatePrivateKeyPath"
}

if ([string]::IsNullOrWhiteSpace($Version)) {
    $pubspecVersion = Select-String `
        -LiteralPath (Join-Path $appRoot 'pubspec.yaml') `
        -Pattern '^version:\s*(\d+\.\d+\.\d+)' |
        Select-Object -First 1
    if ($null -eq $pubspecVersion) {
        throw 'pubspec.yaml에서 버전을 찾지 못했습니다.'
    }
    $Version = $pubspecVersion.Matches[0].Groups[1].Value
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') {
    throw '버전은 1.2.3 형식이어야 합니다.'
}
if ($Build -le 0) {
    $runNumber = [string]$env:GITHUB_RUN_NUMBER
    $Build = if ($runNumber -match '^\d+$') {
        [int]$runNumber
    }
    else {
        [int](& git -C $appRoot rev-list --count HEAD)
    }
}
if ([string]::IsNullOrWhiteSpace($ReleaseNotes)) {
    $ReleaseNotes = (& git -C $appRoot log -1 --pretty=%s).Trim()
}
$commitSha = (& git -C $appRoot rev-parse HEAD).Trim().ToLowerInvariant()
if ($commitSha -notmatch '^[0-9a-f]{40}$') {
    throw '현재 Git 커밋 SHA를 확인하지 못했습니다.'
}

$flutter = (Get-Command flutter -ErrorAction Stop).Source
$dart = (Get-Command dart -ErrorAction Stop).Source
$innoCompiler = Resolve-InnoCompiler
$installerDirectory = Join-Path $appRoot 'dist\installer'
$installerPath = Join-Path $installerDirectory 'NinetyNineSellerSetup.exe'
$hashPath = Join-Path $installerDirectory 'NinetyNineSellerSetup.sha256'
$payloadPath = Join-Path $installerDirectory 'latest.payload.json'
$manifestPath = Join-Path $installerDirectory 'latest.json'
$productionRecognitionModel = 'gpt-5.6-terra'
$productionRecognitionReviewModel = 'gpt-5.6-sol'
$productionMarketModel = 'gpt-5.6-terra'

Push-Location $appRoot
try {
    Invoke-CheckedCommand `
        -FilePath 'powershell.exe' `
        -Arguments @(
            '-NoProfile',
            '-NonInteractive',
            '-ExecutionPolicy', 'Bypass',
            '-File', (Join-Path $PSScriptRoot 'verify_source_secrets.ps1')
        ) `
        -FailureMessage '소스 비밀 검사에 실패했습니다.'
    Invoke-CheckedCommand `
        -FilePath $flutter `
        -Arguments @('pub', 'get') `
        -FailureMessage 'Flutter 패키지 확인에 실패했습니다.'
    if (-not $SkipTests) {
        Invoke-CheckedCommand `
            -FilePath $flutter `
            -Arguments @('analyze') `
            -FailureMessage '정적 분석에 실패했습니다.'
        Invoke-CheckedCommand `
            -FilePath $flutter `
            -Arguments @('test') `
            -FailureMessage '자동 테스트에 실패했습니다.'
    }
    $buildArguments = @(
        'build',
        'windows',
        '--release',
        "--build-name=$Version",
        "--build-number=$Build",
        "--dart-define=APP_VERSION=$Version",
        "--dart-define=APP_BUILD=$Build",
        "--dart-define=UPDATE_MANIFEST_URL=$ManifestUrl",
        "--dart-define=UPDATE_SIGNING_KEY_ID=$UpdateKeyId",
        "--dart-define=UPDATE_SIGNING_PUBLIC_KEY=$UpdatePublicKey",
        "--dart-define=NINETY_NINE_RECOGNITION_MODEL=$productionRecognitionModel",
        "--dart-define=NINETY_NINE_RECOGNITION_REVIEW_MODEL=$productionRecognitionReviewModel",
        "--dart-define=NINETY_NINE_MARKET_MODEL=$productionMarketModel"
    )
    Invoke-CheckedCommand `
        -FilePath $flutter `
        -Arguments $buildArguments `
        -FailureMessage 'Windows 릴리스 빌드에 실패했습니다.'
    Invoke-CheckedCommand `
        -FilePath $innoCompiler `
        -Arguments @(
            "/DMyAppVersion=$Version",
            "/DMyAppBuild=$Build",
            (Join-Path $appRoot 'windows_installer.iss')
        ) `
        -FailureMessage 'Windows 설치 프로그램 생성에 실패했습니다.'
}
finally {
    Pop-Location
}

if (-not (Test-Path -LiteralPath $installerPath -PathType Leaf)) {
    throw "생성된 설치 프로그램을 찾지 못했습니다: $installerPath"
}
$installerItem = Get-Item -LiteralPath $installerPath
$installerHash = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA256).Hash.ToUpperInvariant()
[IO.File]::WriteAllText($hashPath, $installerHash, [Text.UTF8Encoding]::new($false))

if ($SkipUpload) {
    Write-Host ''
    Write-Host "로컬 릴리스 빌드 완료: $Version+$Build ($($commitSha.Substring(0, 12)))" -ForegroundColor Green
    Write-Host "설치 파일: $installerPath"
    Write-Host "SHA-256: $installerHash"
    return
}

$dropboxConfig = [PSCustomObject]@{
    appKey = $DropboxAppKey
    refreshToken = $DropboxRefreshToken
    refreshTokenProtected = if (
        $null -ne $config -and
        $config.PSObject.Properties.Name -contains 'refreshTokenProtected'
    ) {
        [string]$config.refreshTokenProtected
    }
    else {
        ''
    }
}
$accessToken = Get-DropboxAccessToken -Config $dropboxConfig
try {
    $installerDropboxPath = "$DropboxRoot/releases/NinetyNineSellerSetup-$Version-$Build.exe"
    Send-DropboxFile `
        -AccessToken $accessToken `
        -SourcePath $installerPath `
        -DropboxPath $installerDropboxPath | Out-Null
    $installerSharedUrl = Get-DropboxSharedLink `
        -AccessToken $accessToken `
        -DropboxPath $installerDropboxPath
    $installerPublicUrl = ConvertTo-DropboxDirectDownloadUrl -SharedUrl $installerSharedUrl

    $payload = [ordered]@{
        enabled = $true
        version = $Version
        build = $Build
        commitSha = $commitSha
        publishedAt = [DateTime]::UtcNow.ToString('o')
        installerUrl = $installerPublicUrl
        installerSha256 = $installerHash
        installerSize = [long]$installerItem.Length
        releaseNotes = $ReleaseNotes
        mandatory = [bool]$Mandatory
    }
    Write-Utf8JsonFile -Path $payloadPath -Value $payload
    Invoke-CheckedCommand `
        -FilePath $dart `
        -Arguments @(
            'run',
            (Join-Path $PSScriptRoot 'update_manifest_signing.dart'),
            'sign',
            '--private-key', $UpdatePrivateKeyPath,
            '--payload', $payloadPath,
            '--output', $manifestPath
        ) `
        -FailureMessage '업데이트 매니페스트 서명에 실패했습니다.'
    Invoke-CheckedCommand `
        -FilePath $dart `
        -Arguments @(
            'run',
            (Join-Path $PSScriptRoot 'update_manifest_signing.dart'),
            'verify',
            '--manifest', $manifestPath,
            '--key-id', $UpdateKeyId,
            '--public-key', $UpdatePublicKey
        ) `
        -FailureMessage '업데이트 매니페스트 검증에 실패했습니다.'

    $versionManifestPath = "$DropboxRoot/manifests/$Version-$Build.json"
    Send-DropboxFile `
        -AccessToken $accessToken `
        -SourcePath $manifestPath `
        -DropboxPath $versionManifestPath | Out-Null
    Remove-OldDropboxReleases `
        -AccessToken $accessToken `
        -DropboxRoot $DropboxRoot `
        -Retain 3
    Send-DropboxFile `
        -AccessToken $accessToken `
        -SourcePath $manifestPath `
        -DropboxPath "$DropboxRoot/latest.json" | Out-Null
}
finally {
    $accessToken = $null
    $DropboxRefreshToken = $null
}

if ($null -ne $config) {
    $config.lastVersion = $Version
    $config.lastBuild = $Build
    Write-Utf8JsonFile -Path $ConfigPath -Value $config
}
Write-Host ''
Write-Host "배포 완료: $Version+$Build ($($commitSha.Substring(0, 12)))" -ForegroundColor Green
Write-Host "설치 파일: $installerPath"
Write-Host "SHA-256: $installerHash"
