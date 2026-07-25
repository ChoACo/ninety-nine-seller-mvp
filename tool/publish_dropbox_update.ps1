param(
    [string]$Version,
    [int]$Build = 0,
    [string]$ReleaseNotes,
    [switch]$Mandatory,
    [switch]$SkipTests,
    [switch]$SkipUpload,
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'release_config.local.json')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'dropbox_release_common.ps1')
. (Join-Path $PSScriptRoot 'release_signing_common.ps1')

function Get-RequiredConfigString {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$SectionName
    )

    if ($null -eq $Object -or
        -not ($Object.PSObject.Properties.Name -contains $Name) -or
        [string]::IsNullOrWhiteSpace([string]$Object.$Name)) {
        throw "$SectionName.$Name is required in release_config.local.json."
    }
    return ([string]$Object.$Name).Trim()
}

function Resolve-ReleaseConfigPath {
    param(
        [Parameter(Mandatory = $true)][string]$Value,
        [Parameter(Mandatory = $true)][string]$ConfigDirectory
    )

    if ([IO.Path]::IsPathRooted($Value)) {
        return [IO.Path]::GetFullPath($Value)
    }
    return [IO.Path]::GetFullPath((Join-Path $ConfigDirectory $Value))
}

function Assert-PathOutsideSourceTree {
    param(
        [Parameter(Mandatory = $true)][string]$CandidatePath,
        [Parameter(Mandatory = $true)][string]$SourceRoot
    )

    $candidate = [IO.Path]::GetFullPath($CandidatePath).TrimEnd('\', '/')
    $source = [IO.Path]::GetFullPath($SourceRoot).TrimEnd('\', '/')
    if ($candidate.Equals($source, [StringComparison]::OrdinalIgnoreCase) -or
        $candidate.StartsWith($source + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The Ed25519 private key must be stored outside the source tree.'
    }
}

$appRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    throw "Dropbox 배포 설정이 없습니다. tool\setup_dropbox_release.ps1을 먼저 실행하세요: $ConfigPath"
}
$config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-SafeDropboxRoot -DropboxRoot ([string]$config.dropboxRoot)
if ([string]::IsNullOrWhiteSpace([string]$config.manifestPublicUrl)) {
    throw 'manifestPublicUrl이 설정되지 않았습니다. Dropbox 연결을 다시 설정해 주세요.'
}
$codeSigning = if ($config.PSObject.Properties.Name -contains 'codeSigning') {
    $config.codeSigning
}
else {
    $null
}
$updateSigning = if ($config.PSObject.Properties.Name -contains 'updateSigning') {
    $config.updateSigning
}
else {
    $null
}
$directOpenAi = if ($config.PSObject.Properties.Name -contains 'directOpenAi') {
    $config.directOpenAi
}
else {
    $null
}
$certificateThumbprint = Get-RequiredConfigString `
    -Object $codeSigning `
    -Name 'certificateThumbprint' `
    -SectionName 'codeSigning'
$certificateSha256 = Get-RequiredConfigString `
    -Object $codeSigning `
    -Name 'certificateSha256' `
    -SectionName 'codeSigning'
$publisher = Get-RequiredConfigString `
    -Object $codeSigning `
    -Name 'publisher' `
    -SectionName 'codeSigning'
$timestampUrl = Get-RequiredConfigString `
    -Object $codeSigning `
    -Name 'timestampUrl' `
    -SectionName 'codeSigning'
$configuredSignToolPath = if ($null -ne $codeSigning -and
    $codeSigning.PSObject.Properties.Name -contains 'signToolPath') {
    [string]$codeSigning.signToolPath
}
else {
    ''
}
$updateSigningKeyId = Get-RequiredConfigString `
    -Object $updateSigning `
    -Name 'keyId' `
    -SectionName 'updateSigning'
$updateSigningPublicKey = Get-RequiredConfigString `
    -Object $updateSigning `
    -Name 'publicKey' `
    -SectionName 'updateSigning'
$privateKeyConfiguredPath = Get-RequiredConfigString `
    -Object $updateSigning `
    -Name 'privateKeyPath' `
    -SectionName 'updateSigning'
$openAiKeyProtected = Get-RequiredConfigString `
    -Object $directOpenAi `
    -Name 'apiKeyProtected' `
    -SectionName 'directOpenAi'
$recognitionModel = Get-RequiredConfigString `
    -Object $directOpenAi `
    -Name 'recognitionModel' `
    -SectionName 'directOpenAi'
$recognitionReviewModel = if ($null -ne $directOpenAi -and
    $directOpenAi.PSObject.Properties.Name -contains 'recognitionReviewModel' -and
    -not [string]::IsNullOrWhiteSpace([string]$directOpenAi.recognitionReviewModel)) {
    ([string]$directOpenAi.recognitionReviewModel).Trim()
}
else {
    $recognitionModel
}
$marketModel = Get-RequiredConfigString `
    -Object $directOpenAi `
    -Name 'marketModel' `
    -SectionName 'directOpenAi'
$configDirectory = Split-Path -Parent ([IO.Path]::GetFullPath($ConfigPath))
$updateSigningPrivateKeyPath = Resolve-ReleaseConfigPath `
    -Value $privateKeyConfiguredPath `
    -ConfigDirectory $configDirectory
Assert-PathOutsideSourceTree `
    -CandidatePath $updateSigningPrivateKeyPath `
    -SourceRoot $appRoot
if (-not (Test-Path -LiteralPath $updateSigningPrivateKeyPath -PathType Leaf)) {
    throw "The Ed25519 private key was not found: $updateSigningPrivateKeyPath"
}
$signingCertificate = Get-CodeSigningCertificate `
    -Thumbprint $certificateThumbprint `
    -ExpectedCertificateSha256 $certificateSha256 `
    -ExpectedPublisher $publisher
$signToolPath = Resolve-SignToolPath -ConfiguredPath $configuredSignToolPath
$publisher = $signingCertificate.Subject
$certificateSha256 = Get-CertificateSha256 -Certificate $signingCertificate

$versionPattern = '^\d+\.\d+\.\d+$'
$lastVersion = if ($config.PSObject.Properties.Name -contains 'lastVersion') {
    [string]$config.lastVersion
}
else {
    '0.1.0'
}
if ($lastVersion -notmatch $versionPattern) {
    throw "마지막 배포 버전 형식이 올바르지 않습니다: $lastVersion"
}
$versionParts = @($lastVersion -split '\.' | ForEach-Object { [int]$_ })
$suggestedVersion = '{0}.{1}.{2}' -f $versionParts[0], $versionParts[1], ($versionParts[2] + 1)
if ([string]::IsNullOrWhiteSpace($Version)) {
    $versionInput = (Read-Host "새 버전 [$suggestedVersion]").Trim()
    $Version = if ([string]::IsNullOrWhiteSpace($versionInput)) {
        $suggestedVersion
    }
    else {
        $versionInput
    }
}
if ($Version -notmatch $versionPattern) {
    throw '버전은 1.2.3 형식이어야 합니다.'
}

$lastBuild = if ($config.PSObject.Properties.Name -contains 'lastBuild') {
    [int]$config.lastBuild
}
else {
    0
}
if ($Build -le 0) {
    $Build = $lastBuild + 1
}
if ($Build -le $lastBuild) {
    throw "빌드 번호는 이전 값 $lastBuild 보다 커야 합니다."
}
if ([string]::IsNullOrWhiteSpace($ReleaseNotes)) {
    $ReleaseNotes = (Read-Host '업데이트 내용 [안정성 및 사용성 개선]').Trim()
    if ([string]::IsNullOrWhiteSpace($ReleaseNotes)) {
        $ReleaseNotes = '안정성 및 사용성 개선'
    }
}

$flutterCommand = Get-Command flutter.bat -ErrorAction SilentlyContinue
$flutterPath = if ($null -ne $flutterCommand) {
    [string]$flutterCommand.Source
}
else {
    'C:\Users\rlaal\Documents\flutter\bin\flutter.bat'
}
if (-not (Test-Path -LiteralPath $flutterPath -PathType Leaf)) {
    throw "Flutter를 찾지 못했습니다: $flutterPath"
}
$dartPath = Join-Path (Split-Path -Parent $flutterPath) 'dart.bat'
if (-not (Test-Path -LiteralPath $dartPath -PathType Leaf)) {
    throw "Dart를 찾지 못했습니다: $dartPath"
}
$innoCandidates = @(
    'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
    'C:\Program Files\Inno Setup 6\ISCC.exe'
)
$innoCompiler = $innoCandidates |
    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
    Select-Object -First 1
if ([string]::IsNullOrWhiteSpace([string]$innoCompiler)) {
    throw 'Inno Setup 6 컴파일러(ISCC.exe)를 찾지 못했습니다.'
}
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $windowsPowerShell -PathType Leaf)) {
    throw "Windows PowerShell was not found: $windowsPowerShell"
}
$signReleaseScript = Join-Path $PSScriptRoot 'sign_release_file.ps1'
# ISCC receives this through /S<name>=..., where embedded quotes are escaped
# into literal backslashes. These tool paths are resolved inside the current
# workspace and contain no spaces, so pass them unquoted to preserve the $f
# placeholder for Inno Setup's temporary setup/uninstaller files.
$innoSignToolCommand = $windowsPowerShell +
    ' -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ' +
    $signReleaseScript + ' -FilePath $f'

Write-Host ''
Write-Host "Ninety Nine Seller $Version+$Build 배포를 시작합니다." -ForegroundColor Cyan
Push-Location $appRoot
try {
    Invoke-CheckedCommand `
        -FilePath $windowsPowerShell `
        -Arguments @(
            '-NoProfile',
            '-NonInteractive',
            '-ExecutionPolicy', 'Bypass',
            '-File', (Join-Path $PSScriptRoot 'verify_source_secrets.ps1'),
            '-SourceRoot', $appRoot
        ) `
        -FailureMessage '소스 비밀검사에 실패했습니다.'

    Invoke-CheckedCommand `
        -FilePath $flutterPath `
        -Arguments @('pub', 'get') `
        -FailureMessage 'Flutter 패키지 확인에 실패했습니다.'

    $preflightDirectory = Join-Path `
        ([IO.Path]::GetTempPath()) `
        ('ninety_nine_signing_preflight_' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $preflightDirectory -Force | Out-Null
    try {
        $preflightPayload = Join-Path $preflightDirectory 'payload.json'
        $preflightManifest = Join-Path $preflightDirectory 'manifest.json'
        Write-Utf8JsonFile -Path $preflightPayload -Value ([ordered]@{ enabled = $false })
        Invoke-CheckedCommand `
            -FilePath $dartPath `
            -Arguments @(
                'run',
                'tool/update_manifest_signing.dart',
                'sign',
                '--private-key', $updateSigningPrivateKeyPath,
                '--payload', $preflightPayload,
                '--output', $preflightManifest
            ) `
            -FailureMessage 'Ed25519 업데이트 서명 키 사전 검증에 실패했습니다.'
        Invoke-CheckedCommand `
            -FilePath $dartPath `
            -Arguments @(
                'run',
                'tool/update_manifest_signing.dart',
                'verify',
                '--manifest', $preflightManifest,
                '--key-id', $updateSigningKeyId,
                '--public-key', $updateSigningPublicKey
            ) `
            -FailureMessage '앱에 내장할 Ed25519 공개키가 개인 키와 일치하지 않습니다.'
    }
    finally {
        if (Test-Path -LiteralPath $preflightDirectory) {
            Remove-Item -LiteralPath $preflightDirectory -Recurse -Force
        }
    }
    if (-not $SkipTests) {
        Invoke-CheckedCommand `
            -FilePath $windowsPowerShell `
            -Arguments @(
                '-NoProfile',
                '-NonInteractive',
                '-ExecutionPolicy', 'Bypass',
                '-File', (Join-Path $PSScriptRoot 'test_dropbox_release_common.ps1')
            ) `
            -FailureMessage 'Dropbox 최근 릴리스 3개 보존 테스트에 실패했습니다.'

        Invoke-CheckedCommand `
            -FilePath $flutterPath `
            -Arguments @('analyze') `
            -FailureMessage '정적 분석에 실패했습니다.'

        $testOutputDirectory = Join-Path `
            ([IO.Path]::GetTempPath()) `
            ('ninety_nine_release_test_' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $testOutputDirectory -Force | Out-Null
        $previousOutputOverride = $env:NINETY_NINE_OUTPUT_DIR
        try {
            $env:NINETY_NINE_OUTPUT_DIR = $testOutputDirectory
            Invoke-CheckedCommand `
                -FilePath $flutterPath `
                -Arguments @('test') `
                -FailureMessage '자동 테스트에 실패했습니다.'
        }
        finally {
            $env:NINETY_NINE_OUTPUT_DIR = $previousOutputOverride
            if (Test-Path -LiteralPath $testOutputDirectory) {
                Remove-Item -LiteralPath $testOutputDirectory -Recurse -Force
            }
        }
    }

    $dartDefineDirectory = Join-Path `
        ([IO.Path]::GetTempPath()) `
        ('ninety_nine_direct_openai_' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dartDefineDirectory -Force | Out-Null
    $dartDefinePath = Join-Path $dartDefineDirectory 'defines.json'
    $openAiKey = ConvertFrom-ProtectedText -ProtectedText $openAiKeyProtected
    try {
        Write-Utf8JsonFile -Path $dartDefinePath -Value ([ordered]@{
            NINETY_NINE_OPENAI_KEY = $openAiKey
            NINETY_NINE_RECOGNITION_MODEL = $recognitionModel
            NINETY_NINE_RECOGNITION_REVIEW_MODEL = $recognitionReviewModel
            NINETY_NINE_MARKET_MODEL = $marketModel
        })
    
        $buildArguments = @(
        'build',
        'windows',
        '--release',
        "--build-name=$Version",
        "--build-number=$Build",
        "--dart-define=APP_VERSION=$Version+$Build",
        "--dart-define=APP_BUILD=$Build",
        "--dart-define-from-file=$dartDefinePath",
        ('--dart-define=UPDATE_MANIFEST_URL=' + [string]$config.manifestPublicUrl),
        "--dart-define=UPDATE_SIGNING_KEY_ID=$updateSigningKeyId",
        "--dart-define=UPDATE_SIGNING_PUBLIC_KEY=$updateSigningPublicKey"
        )
        Invoke-CheckedCommand `
            -FilePath $flutterPath `
            -Arguments $buildArguments `
            -FailureMessage 'Windows 릴리스 빌드에 실패했습니다.'
    }
    finally {
        $openAiKey = $null
        if (Test-Path -LiteralPath $dartDefineDirectory) {
            Remove-Item -LiteralPath $dartDefineDirectory -Recurse -Force
        }
    }

    $releaseDirectory = Join-Path $appRoot 'build\windows\x64\runner\Release'
    $releaseBinaries = @(Get-ChildItem -LiteralPath $releaseDirectory -Recurse -File |
        Where-Object { $_.Extension.ToLowerInvariant() -in @('.exe', '.dll') })
    if ($releaseBinaries.Count -eq 0) {
        throw "No Windows EXE or DLL files were found to sign: $releaseDirectory"
    }
    foreach ($binary in $releaseBinaries) {
        Invoke-AuthenticodeReleaseSign `
            -FilePath $binary.FullName `
            -CertificateThumbprint $certificateThumbprint `
            -ExpectedPublisher $publisher `
            -ExpectedCertificateSha256 $certificateSha256 `
            -SignToolPath $signToolPath `
            -TimestampUrl $timestampUrl
    }

    $signingEnvironment = [ordered]@{
        NINETY_NINE_SIGNING_CERTIFICATE_THUMBPRINT = $certificateThumbprint
        NINETY_NINE_SIGNING_PUBLISHER = $publisher
        NINETY_NINE_SIGNING_CERTIFICATE_SHA256 = $certificateSha256
        NINETY_NINE_SIGNTOOL_PATH = $signToolPath
        NINETY_NINE_TIMESTAMP_URL = $timestampUrl
    }
    $previousSigningEnvironment = @{}
    try {
        foreach ($entry in $signingEnvironment.GetEnumerator()) {
            $previousSigningEnvironment[$entry.Key] = [Environment]::GetEnvironmentVariable(
                $entry.Key,
                [EnvironmentVariableTarget]::Process
            )
            [Environment]::SetEnvironmentVariable(
                $entry.Key,
                [string]$entry.Value,
                [EnvironmentVariableTarget]::Process
            )
        }
        Invoke-CheckedCommand `
            -FilePath ([string]$innoCompiler) `
            -Arguments @(
                "/DMyAppVersion=$Version",
                "/DMyAppBuild=$Build",
                '/DMySignTool=nncodesign',
                ('/Snncodesign=' + $innoSignToolCommand),
                (Join-Path $appRoot 'windows_installer.iss')
            ) `
            -FailureMessage 'Windows 설치 프로그램 생성에 실패했습니다.'
    }
    finally {
        foreach ($entry in $previousSigningEnvironment.GetEnumerator()) {
            [Environment]::SetEnvironmentVariable(
                $entry.Key,
                $entry.Value,
                [EnvironmentVariableTarget]::Process
            )
        }
    }
}
finally {
    Pop-Location
}

$installerPath = Join-Path $appRoot 'dist\installer\NinetyNineSellerSetup.exe'
if (-not (Test-Path -LiteralPath $installerPath -PathType Leaf)) {
    throw "생성된 설치 프로그램을 찾지 못했습니다: $installerPath"
}
Assert-AuthenticodeReleaseSignature `
    -FilePath $installerPath `
    -ExpectedPublisher $publisher `
    -ExpectedCertificateSha256 $certificateSha256 | Out-Null
$installerItem = Get-Item -LiteralPath $installerPath
$installerHash = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA256).Hash.ToUpperInvariant()

if ($SkipUpload) {
    Write-Host ''
    Write-Host '로컬 서명 예행연습이 완료되었습니다. Dropbox에는 업로드하지 않았습니다.' -ForegroundColor Green
    Write-Host "버전: $Version+$Build"
    Write-Host "서명 설치 파일: $installerPath"
    Write-Host "SHA-256: $installerHash"
    return
}

Write-Host 'Dropbox에 설치 파일을 업로드합니다...' -ForegroundColor Cyan
$accessToken = Get-DropboxAccessToken -Config $config
$installerDropboxPath = "{0}/releases/NinetyNineSellerSetup-{1}-{2}.exe" -f `
    [string]$config.dropboxRoot, $Version, $Build
Send-DropboxFile `
    -AccessToken $accessToken `
    -SourcePath $installerPath `
    -DropboxPath $installerDropboxPath | Out-Null
$installerSharedUrl = Get-DropboxSharedLink `
    -AccessToken $accessToken `
    -DropboxPath $installerDropboxPath
$installerPublicUrl = ConvertTo-DropboxDirectDownloadUrl -SharedUrl $installerSharedUrl

$manifestPayload = [ordered]@{
    enabled = $true
    version = $Version
    build = $Build
    publishedAt = [DateTime]::UtcNow.ToString('o')
    installerUrl = $installerPublicUrl
    installerSha256 = $installerHash
    installerSize = [long]$installerItem.Length
    releaseNotes = $ReleaseNotes
    mandatory = [bool]$Mandatory
    authenticodePublisher = $publisher
    authenticodeCertificateSha256 = $certificateSha256
}
$manifestOutputDirectory = Join-Path $appRoot 'dist\installer'
if (-not (Test-Path -LiteralPath $manifestOutputDirectory)) {
    New-Item -ItemType Directory -Path $manifestOutputDirectory -Force | Out-Null
}
$manifestPayloadPath = Join-Path $manifestOutputDirectory 'latest.payload.json'
$manifestOutputPath = Join-Path $manifestOutputDirectory 'latest.json'
Write-Utf8JsonFile -Path $manifestPayloadPath -Value $manifestPayload
Push-Location $appRoot
try {
    Invoke-CheckedCommand `
        -FilePath $dartPath `
        -Arguments @(
            'run',
            'tool/update_manifest_signing.dart',
            'sign',
            '--private-key', $updateSigningPrivateKeyPath,
            '--payload', $manifestPayloadPath,
            '--output', $manifestOutputPath
        ) `
        -FailureMessage 'schema 2 업데이트 매니페스트 서명에 실패했습니다.'
    Invoke-CheckedCommand `
        -FilePath $dartPath `
        -Arguments @(
            'run',
            'tool/update_manifest_signing.dart',
            'verify',
            '--manifest', $manifestOutputPath,
            '--key-id', $updateSigningKeyId,
            '--public-key', $updateSigningPublicKey
        ) `
        -FailureMessage '게시 전 업데이트 매니페스트 서명 검증에 실패했습니다.'
}
finally {
    Pop-Location
}

$versionedManifestPath = "{0}/manifests/{1}-{2}.json" -f `
    [string]$config.dropboxRoot, $Version, $Build
Send-DropboxFile `
    -AccessToken $accessToken `
    -SourcePath $manifestOutputPath `
    -DropboxPath $versionedManifestPath | Out-Null

# Keep the current release and the two most recent rollback candidates.
# Pruning happens before latest.json changes, so the previously advertised
# release remains available if cleanup fails.
Remove-OldDropboxReleases `
    -AccessToken $accessToken `
    -DropboxRoot ([string]$config.dropboxRoot) `
    -Retain 3

# latest.json is uploaded last. This is the atomic switch that exposes the new release.
Send-DropboxFile `
    -AccessToken $accessToken `
    -SourcePath $manifestOutputPath `
    -DropboxPath ([string]$config.manifestPath) | Out-Null

$config.lastVersion = $Version
$config.lastBuild = $Build
Write-Utf8JsonFile -Path $ConfigPath -Value $config

Write-Host ''
Write-Host '업데이트 배포가 완료되었습니다.' -ForegroundColor Green
Write-Host "버전: $Version+$Build"
Write-Host "설치 파일: $installerPath"
Write-Host "SHA-256: $installerHash"
Write-Host '직원 앱은 시작할 때와 6시간마다 새 버전을 확인합니다.'
