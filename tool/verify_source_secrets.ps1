param(
    [string]$SourceRoot
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($SourceRoot)) {
    $SourceRoot = Split-Path -Parent $PSScriptRoot
}
$resolvedRoot = [IO.Path]::GetFullPath($SourceRoot)
if (-not (Test-Path -LiteralPath (Join-Path $resolvedRoot '.git'))) {
    throw "Git repository root was not found: $resolvedRoot"
}

$forbiddenFileNames = @(
    '.env',
    '.dev.vars',
    'release_config.local.json'
)
$forbiddenExtensions = @(
    '.pfx', '.p12', '.pem', '.key', '.pvk', '.snk', '.cer', '.crt'
)
$textExtensions = @(
    '.dart', '.ts', '.js', '.mjs', '.json', '.jsonc', '.yaml', '.yml',
    '.toml', '.xml', '.md', '.txt', '.ps1', '.iss', '.cmake', '.gradle',
    '.properties', '.plist', '.entitlements', '.html', '.css', '.sql'
)
$detectors = @(
    [PSCustomObject]@{
        name = 'OpenAI API key'
        pattern = 'sk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{32,}'
    },
    [PSCustomObject]@{
        name = 'private key block'
        pattern = '-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----'
    },
    [PSCustomObject]@{
        name = 'hard-coded bearer token'
        pattern = '(?i)Bearer\s+(?!\[REDACTED\]|\$|<)[A-Za-z0-9._~+/=-]{24,}'
    },
    [PSCustomObject]@{
        name = 'hard-coded credential field'
        pattern = '(?i)(?:api[_-]?key|app[_-]?secret|access[_-]?token|refresh[_-]?token)\s*[:=]\s*["''][A-Za-z0-9._~+/=-]{24,}["'']'
    }
)
$fixtureMarkers = @(
    'local-test-',
    'test-local-',
    'report-refresh-token-at-least-',
    'short-lived-access-token-at-least-',
    'REPLACE_WITH_',
    'sk-or-v1-test-'
)

Push-Location $resolvedRoot
try {
    $candidateFiles = @(& git ls-files --cached --others --exclude-standard)
    if ($LASTEXITCODE -ne 0) {
        throw "Git candidate file listing failed with exit code $LASTEXITCODE."
    }

    $findings = [Collections.Generic.List[string]]::new()
    foreach ($relativePath in $candidateFiles) {
        if ([string]::IsNullOrWhiteSpace($relativePath)) { continue }
        $fullPath = [IO.Path]::GetFullPath((Join-Path $resolvedRoot $relativePath))
        if (-not $fullPath.StartsWith(
                $resolvedRoot + [IO.Path]::DirectorySeparatorChar,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            $findings.Add("$relativePath [path outside repository]")
            continue
        }
        if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { continue }

        $leafName = [IO.Path]::GetFileName($fullPath).ToLowerInvariant()
        $extension = [IO.Path]::GetExtension($fullPath).ToLowerInvariant()
        if ($forbiddenFileNames -contains $leafName -or
            $forbiddenExtensions -contains $extension) {
            $findings.Add("$relativePath [forbidden credential file]")
            continue
        }
        if ($textExtensions -notcontains $extension -and
            $leafName -notin @('.gitignore', '.gitattributes')) {
            continue
        }
        $item = Get-Item -LiteralPath $fullPath
        if ($item.Length -gt 5MB) {
            $findings.Add("$relativePath [text file exceeds 5 MiB scan limit]")
            continue
        }
        try {
            $content = [IO.File]::ReadAllText($fullPath, [Text.Encoding]::UTF8)
        }
        catch {
            $findings.Add("$relativePath [could not decode as UTF-8]")
            continue
        }
        foreach ($detector in $detectors) {
            $matches = [Text.RegularExpressions.Regex]::Matches(
                $content,
                [string]$detector.pattern
            )
            foreach ($match in $matches) {
                $knownFixture = $false
                foreach ($marker in $fixtureMarkers) {
                    if ($match.Value.IndexOf(
                            $marker,
                            [StringComparison]::OrdinalIgnoreCase
                        ) -ge 0) {
                        $knownFixture = $true
                        break
                    }
                }
                if (-not $knownFixture) {
                    $findings.Add("$relativePath [$($detector.name)]")
                }
            }
        }
    }

    if ($findings.Count -gt 0) {
        $message = "Secret scan blocked the source tree:`n - " +
            (($findings | Sort-Object -Unique) -join "`n - ")
        throw $message
    }
}
finally {
    Pop-Location
}

Write-Host "Secret scan passed for $($candidateFiles.Count) Git candidate files." -ForegroundColor Green
