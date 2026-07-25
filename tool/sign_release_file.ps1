param(
    [Parameter(Mandatory = $true)][string]$FilePath,
    [string]$CertificateThumbprint = $env:NINETY_NINE_SIGNING_CERTIFICATE_THUMBPRINT,
    [string]$ExpectedPublisher = $env:NINETY_NINE_SIGNING_PUBLISHER,
    [string]$ExpectedCertificateSha256 = $env:NINETY_NINE_SIGNING_CERTIFICATE_SHA256,
    [string]$SignToolPath = $env:NINETY_NINE_SIGNTOOL_PATH,
    [string]$TimestampUrl = $env:NINETY_NINE_TIMESTAMP_URL
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'release_signing_common.ps1')

foreach ($requiredValue in @(
    @{ Name = 'CertificateThumbprint'; Value = $CertificateThumbprint },
    @{ Name = 'ExpectedPublisher'; Value = $ExpectedPublisher },
    @{ Name = 'ExpectedCertificateSha256'; Value = $ExpectedCertificateSha256 },
    @{ Name = 'SignToolPath'; Value = $SignToolPath },
    @{ Name = 'TimestampUrl'; Value = $TimestampUrl }
)) {
    if ([string]::IsNullOrWhiteSpace([string]$requiredValue.Value)) {
        throw "$($requiredValue.Name) is required for release signing."
    }
}

Invoke-AuthenticodeReleaseSign `
    -FilePath ([IO.Path]::GetFullPath($FilePath)) `
    -CertificateThumbprint $CertificateThumbprint `
    -ExpectedPublisher $ExpectedPublisher `
    -ExpectedCertificateSha256 $ExpectedCertificateSha256 `
    -SignToolPath $SignToolPath `
    -TimestampUrl $TimestampUrl
