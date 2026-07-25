Set-StrictMode -Version Latest

$script:consoleUtf8Encoding = [Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $script:consoleUtf8Encoding
[Console]::OutputEncoding = $script:consoleUtf8Encoding
$OutputEncoding = $script:consoleUtf8Encoding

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
        $hash = $hasher.ComputeHash($Certificate.RawData)
        return ([BitConverter]::ToString($hash)).Replace('-', '').ToUpperInvariant()
    }
    finally {
        $hasher.Dispose()
    }
}

function Get-CodeSigningCertificate {
    param(
        [Parameter(Mandatory = $true)][string]$Thumbprint,
        [Parameter(Mandatory = $true)][string]$ExpectedCertificateSha256,
        [Parameter(Mandatory = $true)][string]$ExpectedPublisher
    )

    $normalizedThumbprint = Normalize-CertificateHex `
        -Value $Thumbprint `
        -ExpectedLength 40 `
        -FieldName 'codeSigning.certificateThumbprint'
    $expectedSha256 = Normalize-CertificateHex `
        -Value $ExpectedCertificateSha256 `
        -ExpectedLength 64 `
        -FieldName 'codeSigning.certificateSha256'
    $certificatePath = "Cert:\CurrentUser\My\$normalizedThumbprint"
    $certificate = Get-Item -LiteralPath $certificatePath -ErrorAction SilentlyContinue
    if ($null -eq $certificate) {
        throw "The code-signing certificate is not installed for this user: $normalizedThumbprint"
    }
    if (-not $certificate.HasPrivateKey) {
        throw 'The selected code-signing certificate does not have a private key.'
    }
    if ($certificate.NotBefore.ToUniversalTime() -gt [DateTime]::UtcNow -or
        $certificate.NotAfter.ToUniversalTime() -le [DateTime]::UtcNow) {
        throw 'The selected code-signing certificate is not currently valid.'
    }
    $codeSigningOid = '1.3.6.1.5.5.7.3.3'
    $hasCodeSigningUsage = $false
    foreach ($extension in $certificate.Extensions) {
        if ($extension.Oid.Value -ne '2.5.29.37') { continue }
        $enhancedKeyUsage = [Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]$extension
        if ($enhancedKeyUsage.EnhancedKeyUsages | Where-Object { $_.Value -eq $codeSigningOid }) {
            $hasCodeSigningUsage = $true
            break
        }
    }
    if (-not $hasCodeSigningUsage) {
        throw 'The selected certificate is not valid for code signing.'
    }
    if ($certificate.Subject -ne $ExpectedPublisher.Trim()) {
        throw "The code-signing publisher does not match the release configuration: $($certificate.Subject)"
    }
    $actualSha256 = Get-CertificateSha256 -Certificate $certificate
    if ($actualSha256 -ne $expectedSha256) {
        throw 'The code-signing certificate SHA-256 does not match the release configuration.'
    }
    return $certificate
}

function Resolve-SignToolPath {
    param([string]$ConfiguredPath)

    if (-not [string]::IsNullOrWhiteSpace($ConfiguredPath)) {
        $candidate = [IO.Path]::GetFullPath($ConfiguredPath)
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            throw "signtool.exe was not found at the configured path: $candidate"
        }
        return $candidate
    }

    $command = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if ($null -ne $command) {
        return [string]$command.Source
    }

    $kitsRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    if (Test-Path -LiteralPath $kitsRoot -PathType Container) {
        $candidates = Get-ChildItem -LiteralPath $kitsRoot -Directory -ErrorAction SilentlyContinue |
            Sort-Object -Property Name -Descending |
            ForEach-Object { Join-Path $_.FullName 'x64\signtool.exe' } |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }
        $resolved = $candidates | Select-Object -First 1
        if (-not [string]::IsNullOrWhiteSpace([string]$resolved)) {
            return [string]$resolved
        }
    }
    throw 'signtool.exe was not found. Install the Windows 10/11 SDK or set codeSigning.signToolPath.'
}

function Assert-AuthenticodeReleaseSignature {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$ExpectedPublisher,
        [Parameter(Mandatory = $true)][string]$ExpectedCertificateSha256
    )

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        throw "The signed file was not found: $FilePath"
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $FilePath
    if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate) {
        throw "The Authenticode signature is not valid: $FilePath (status=$($signature.Status))"
    }
    if ($signature.SignerCertificate.Subject -ne $ExpectedPublisher.Trim()) {
        throw "The Authenticode publisher is not trusted for this release: $FilePath"
    }
    $expectedSha256 = Normalize-CertificateHex `
        -Value $ExpectedCertificateSha256 `
        -ExpectedLength 64 `
        -FieldName 'codeSigning.certificateSha256'
    $actualSha256 = Get-CertificateSha256 -Certificate $signature.SignerCertificate
    if ($actualSha256 -ne $expectedSha256) {
        throw "The Authenticode certificate is not trusted for this release: $FilePath"
    }
    return $signature
}

function Invoke-AuthenticodeReleaseSign {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$CertificateThumbprint,
        [Parameter(Mandatory = $true)][string]$ExpectedPublisher,
        [Parameter(Mandatory = $true)][string]$ExpectedCertificateSha256,
        [Parameter(Mandatory = $true)][string]$SignToolPath,
        [Parameter(Mandatory = $true)][string]$TimestampUrl,
        [string]$Description = 'Ninety Nine Seller'
    )

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        throw "The file to sign was not found: $FilePath"
    }
    $certificate = Get-CodeSigningCertificate `
        -Thumbprint $CertificateThumbprint `
        -ExpectedCertificateSha256 $ExpectedCertificateSha256 `
        -ExpectedPublisher $ExpectedPublisher
    $resolvedSignTool = Resolve-SignToolPath -ConfiguredPath $SignToolPath
    $normalizedTimestampUrl = $TimestampUrl.Trim()
    $timestampUri = $null
    if (-not [Uri]::TryCreate($normalizedTimestampUrl, [UriKind]::Absolute, [ref]$timestampUri) -or
        @('http', 'https') -notcontains $timestampUri.Scheme) {
        throw 'codeSigning.timestampUrl must be an HTTP or HTTPS URL.'
    }
    # Windows SDK SignTool versions bundled with some machines reject a
    # host-only RFC 3161 endpoint when System.Uri adds its implicit trailing
    # slash. Pass the validated configured spelling without trailing slashes.
    $normalizedTimestampUrl = $normalizedTimestampUrl.TrimEnd('/')

    & $resolvedSignTool @(
        'sign',
        '/sha1', $certificate.Thumbprint,
        '/fd', 'SHA256',
        '/tr', $normalizedTimestampUrl,
        '/td', 'SHA256',
        '/d', $Description,
        $FilePath
    )
    if ($LASTEXITCODE -ne 0) {
        throw "signtool.exe failed while signing $FilePath (exitCode=$LASTEXITCODE)"
    }
    Assert-AuthenticodeReleaseSignature `
        -FilePath $FilePath `
        -ExpectedPublisher $ExpectedPublisher `
        -ExpectedCertificateSha256 $ExpectedCertificateSha256 | Out-Null
}
