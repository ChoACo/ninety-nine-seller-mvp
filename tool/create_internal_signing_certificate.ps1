param(
    [string]$OutputDirectory = (Join-Path $env:LOCALAPPDATA 'NinetyNineSeller\release-signing'),
    [string]$RootSubject = 'CN=Ninety Nine Internal Root CA',
    [string]$PublisherSubject = 'CN=Ninety Nine Seller',
    [ValidateRange(1, 20)][int]$RootValidityYears = 10,
    [ValidateRange(1, 10)][int]$PublisherValidityYears = 3,
    [Security.SecureString]$PfxPassword,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'release_signing_common.ps1')

function Assert-OutsideSourceTree {
    param(
        [Parameter(Mandatory = $true)][string]$CandidatePath,
        [Parameter(Mandatory = $true)][string]$SourceRoot
    )

    $candidate = [IO.Path]::GetFullPath($CandidatePath).TrimEnd('\', '/')
    $source = [IO.Path]::GetFullPath($SourceRoot).TrimEnd('\', '/')
    if ($candidate.Equals($source, [StringComparison]::OrdinalIgnoreCase) -or
        $candidate.StartsWith($source + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Certificate private keys must be created outside the source tree.'
    }
}

function Protect-PrivateFileAcl {
    param([Parameter(Mandatory = $true)][string]$Path)

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $acl = New-Object Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $rule = New-Object Security.AccessControl.FileSystemAccessRule(
        $identity,
        [Security.AccessControl.FileSystemRights]::FullControl,
        [Security.AccessControl.AccessControlType]::Allow
    )
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $Path -AclObject $acl
}

function Write-Utf8Json {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Value
    )

    $json = $Value | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($Path, $json, [Text.UTF8Encoding]::new($false))
}

$appRoot = Split-Path -Parent $PSScriptRoot
$resolvedOutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
Assert-OutsideSourceTree -CandidatePath $resolvedOutputDirectory -SourceRoot $appRoot
New-Item -ItemType Directory -Path $resolvedOutputDirectory -Force | Out-Null

$rootCerPath = Join-Path $resolvedOutputDirectory 'NinetyNineInternalRootCA.cer'
$publisherCerPath = Join-Path $resolvedOutputDirectory 'NinetyNineSellerCodeSigning.cer'
$rootPfxPath = Join-Path $resolvedOutputDirectory 'NinetyNineInternalRootCA.private.pfx'
$publisherPfxPath = Join-Path $resolvedOutputDirectory 'NinetyNineSellerCodeSigning.private.pfx'
$bundlePath = Join-Path $resolvedOutputDirectory 'release_trust_bundle.json'
$outputFiles = @($rootCerPath, $publisherCerPath, $rootPfxPath, $publisherPfxPath, $bundlePath)
if (-not $Force) {
    $existing = @($outputFiles | Where-Object { Test-Path -LiteralPath $_ })
    if ($existing.Count -gt 0) {
        throw "Signing material already exists. Use a new directory or explicitly pass -Force: $($existing -join ', ')"
    }
}
if ($null -eq $PfxPassword) {
    $PfxPassword = Read-Host 'Enter a strong backup password for both private PFX files' -AsSecureString
}

$rootCertificate = New-SelfSignedCertificate `
    -Type Custom `
    -Subject $RootSubject `
    -FriendlyName 'Ninety Nine Internal Root CA' `
    -CertStoreLocation 'Cert:\CurrentUser\My' `
    -KeyAlgorithm RSA `
    -KeyLength 4096 `
    -HashAlgorithm SHA256 `
    -KeySpec Signature `
    -KeyExportPolicy Exportable `
    -KeyUsage CertSign, CRLSign, DigitalSignature `
    -NotBefore (Get-Date).AddMinutes(-5) `
    -NotAfter (Get-Date).AddYears($RootValidityYears) `
    -TextExtension @('2.5.29.19={critical}{text}ca=true&pathlength=1')

try {
    $publisherCertificate = New-SelfSignedCertificate `
        -Type Custom `
        -Subject $PublisherSubject `
        -FriendlyName 'Ninety Nine Seller Code Signing' `
        -Signer $rootCertificate `
        -CertStoreLocation 'Cert:\CurrentUser\My' `
        -KeyAlgorithm RSA `
        -KeyLength 3072 `
        -HashAlgorithm SHA256 `
        -KeySpec Signature `
        -KeyExportPolicy Exportable `
        -KeyUsage DigitalSignature `
        -NotBefore (Get-Date).AddMinutes(-5) `
        -NotAfter (Get-Date).AddYears($PublisherValidityYears) `
        -TextExtension @(
            '2.5.29.19={critical}{text}ca=false',
            '2.5.29.37={critical}{text}1.3.6.1.5.5.7.3.3'
        )

    Export-Certificate -Cert $rootCertificate -FilePath $rootCerPath -Type CERT -Force | Out-Null
    Export-Certificate -Cert $publisherCertificate -FilePath $publisherCerPath -Type CERT -Force | Out-Null
    Import-Certificate `
        -FilePath $rootCerPath `
        -CertStoreLocation 'Cert:\CurrentUser\Root' | Out-Null
    Import-Certificate `
        -FilePath $publisherCerPath `
        -CertStoreLocation 'Cert:\CurrentUser\TrustedPublisher' | Out-Null
    Export-PfxCertificate `
        -Cert $rootCertificate `
        -FilePath $rootPfxPath `
        -Password $PfxPassword `
        -CryptoAlgorithmOption AES256_SHA256 `
        -Force | Out-Null
    Export-PfxCertificate `
        -Cert $publisherCertificate `
        -FilePath $publisherPfxPath `
        -Password $PfxPassword `
        -CryptoAlgorithmOption AES256_SHA256 `
        -Force | Out-Null
    Protect-PrivateFileAcl -Path $rootPfxPath
    Protect-PrivateFileAcl -Path $publisherPfxPath

    $rootSha256 = Get-CertificateSha256 -Certificate $rootCertificate
    $publisherSha256 = Get-CertificateSha256 -Certificate $publisherCertificate
    $bundle = [ordered]@{
        schema = 1
        createdAtUtc = [DateTime]::UtcNow.ToString('o')
        rootCertificateFile = [IO.Path]::GetFileName($rootCerPath)
        rootSubject = $rootCertificate.Subject
        rootCertificateSha256 = $rootSha256
        publisherCertificateFile = [IO.Path]::GetFileName($publisherCerPath)
        publisherSubject = $publisherCertificate.Subject
        publisherCertificateThumbprint = $publisherCertificate.Thumbprint.ToUpperInvariant()
        publisherCertificateSha256 = $publisherSha256
    }
    Write-Utf8Json -Path $bundlePath -Value $bundle

    Write-Host ''
    Write-Host 'Internal release certificates were created.' -ForegroundColor Green
    Write-Host "Public employee trust bundle: $resolvedOutputDirectory"
    Write-Host "Publisher: $($publisherCertificate.Subject)"
    Write-Host "Publisher SHA-1 thumbprint: $($publisherCertificate.Thumbprint.ToUpperInvariant())"
    Write-Host "Publisher certificate SHA-256: $publisherSha256"
    Write-Host 'Only the two .cer files and release_trust_bundle.json may be copied to employee PCs.'
    Write-Host 'Never distribute or commit either .private.pfx file.' -ForegroundColor Yellow
}
catch {
    throw
}
