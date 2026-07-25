param(
    [Parameter(Mandatory = $true)][string]$BundleDirectory,
    [string]$ExpectedRootSha256,
    [string]$ExpectedPublisherSha256
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Normalize-CertificateHex {
    param(
        [Parameter(Mandatory = $true)][string]$Value,
        [Parameter(Mandatory = $true)][int]$ExpectedLength,
        [Parameter(Mandatory = $true)][string]$FieldName
    )

    $normalized = ($Value -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    if ($normalized.Length -ne $ExpectedLength -or
        $normalized -notmatch ('^[0-9A-F]{' + $ExpectedLength + '}$')) {
        throw "$FieldName must contain exactly $ExpectedLength hexadecimal characters."
    }
    return $normalized
}

function Get-CertificateSha256 {
    param(
        [Parameter(Mandatory = $true)]
        [Security.Cryptography.X509Certificates.X509Certificate2]$Certificate
    )

    $hasher = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString(
            $hasher.ComputeHash($Certificate.RawData)
        )).Replace('-', '').ToUpperInvariant()
    }
    finally {
        $hasher.Dispose()
    }
}

function Get-BasicConstraints {
    param(
        [Parameter(Mandatory = $true)]
        [Security.Cryptography.X509Certificates.X509Certificate2]$Certificate
    )

    foreach ($extension in $Certificate.Extensions) {
        if ($extension.Oid.Value -eq '2.5.29.19') {
            return [Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]$extension
        }
    }
    return $null
}

function Test-CodeSigningUsage {
    param(
        [Parameter(Mandatory = $true)]
        [Security.Cryptography.X509Certificates.X509Certificate2]$Certificate
    )

    foreach ($extension in $Certificate.Extensions) {
        if ($extension.Oid.Value -ne '2.5.29.37') { continue }
        $usage = [Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]$extension
        if ($usage.EnhancedKeyUsages | Where-Object { $_.Value -eq '1.3.6.1.5.5.7.3.3' }) {
            return $true
        }
    }
    return $false
}

$resolvedBundleDirectory = [IO.Path]::GetFullPath($BundleDirectory)
$bundlePath = Join-Path $resolvedBundleDirectory 'release_trust_bundle.json'
if (-not (Test-Path -LiteralPath $bundlePath -PathType Leaf)) {
    throw "release_trust_bundle.json was not found: $bundlePath"
}
$bundle = Get-Content -LiteralPath $bundlePath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($bundle.schema -ne 1) {
    throw "Unsupported trust bundle schema: $($bundle.schema)"
}
foreach ($fileName in @(
    [string]$bundle.rootCertificateFile,
    [string]$bundle.publisherCertificateFile
)) {
    if ([string]::IsNullOrWhiteSpace($fileName) -or
        [IO.Path]::GetFileName($fileName) -ne $fileName -or
        [IO.Path]::GetExtension($fileName) -ne '.cer') {
        throw 'The trust bundle contains an unsafe certificate file name.'
    }
}

$rootPath = Join-Path $resolvedBundleDirectory ([string]$bundle.rootCertificateFile)
$publisherPath = Join-Path $resolvedBundleDirectory ([string]$bundle.publisherCertificateFile)
if (-not (Test-Path -LiteralPath $rootPath -PathType Leaf) -or
    -not (Test-Path -LiteralPath $publisherPath -PathType Leaf)) {
    throw 'One or more public certificate files are missing from the trust bundle.'
}
$rootCertificate = [Security.Cryptography.X509Certificates.X509Certificate2]::new($rootPath)
$publisherCertificate = [Security.Cryptography.X509Certificates.X509Certificate2]::new($publisherPath)
if ($rootCertificate.HasPrivateKey -or $publisherCertificate.HasPrivateKey) {
    throw 'Employee trust bundles must never contain certificate private keys.'
}

$rootSha256 = Get-CertificateSha256 -Certificate $rootCertificate
$publisherSha256 = Get-CertificateSha256 -Certificate $publisherCertificate
$bundleRootSha256 = Normalize-CertificateHex `
    -Value ([string]$bundle.rootCertificateSha256) `
    -ExpectedLength 64 `
    -FieldName 'rootCertificateSha256'
$bundlePublisherSha256 = Normalize-CertificateHex `
    -Value ([string]$bundle.publisherCertificateSha256) `
    -ExpectedLength 64 `
    -FieldName 'publisherCertificateSha256'
if ($rootSha256 -ne $bundleRootSha256 -or $publisherSha256 -ne $bundlePublisherSha256) {
    throw 'A certificate does not match release_trust_bundle.json.'
}
if (-not [string]::IsNullOrWhiteSpace($ExpectedRootSha256) -and
    $rootSha256 -ne (Normalize-CertificateHex -Value $ExpectedRootSha256 -ExpectedLength 64 -FieldName 'ExpectedRootSha256')) {
    throw 'The root certificate does not match the out-of-band SHA-256 fingerprint.'
}
if (-not [string]::IsNullOrWhiteSpace($ExpectedPublisherSha256) -and
    $publisherSha256 -ne (Normalize-CertificateHex -Value $ExpectedPublisherSha256 -ExpectedLength 64 -FieldName 'ExpectedPublisherSha256')) {
    throw 'The publisher certificate does not match the out-of-band SHA-256 fingerprint.'
}

$rootConstraints = Get-BasicConstraints -Certificate $rootCertificate
$publisherConstraints = Get-BasicConstraints -Certificate $publisherCertificate
if ($null -eq $rootConstraints -or -not $rootConstraints.CertificateAuthority -or
    $rootCertificate.Subject -ne $rootCertificate.Issuer) {
    throw 'The root certificate is not a self-issued certificate authority.'
}
if ($null -eq $publisherConstraints -or $publisherConstraints.CertificateAuthority) {
    throw 'The publisher certificate must be an end-entity certificate.'
}
if (-not (Test-CodeSigningUsage -Certificate $publisherCertificate)) {
    throw 'The publisher certificate is not valid for code signing.'
}
if ($publisherCertificate.Issuer -ne $rootCertificate.Subject) {
    throw 'The publisher certificate was not issued by this internal root.'
}

Import-Certificate `
    -FilePath $rootPath `
    -CertStoreLocation 'Cert:\CurrentUser\Root' | Out-Null
if (-not $publisherCertificate.Verify()) {
    throw 'Windows could not build a valid chain from the publisher certificate to the internal root.'
}
Import-Certificate `
    -FilePath $publisherPath `
    -CertStoreLocation 'Cert:\CurrentUser\TrustedPublisher' | Out-Null

Write-Host ''
Write-Host 'Ninety Nine release trust was installed for the current Windows user.' -ForegroundColor Green
Write-Host "Root SHA-256: $rootSha256"
Write-Host "Publisher SHA-256: $publisherSha256"
Write-Host 'No private key was installed on this employee PC.'
