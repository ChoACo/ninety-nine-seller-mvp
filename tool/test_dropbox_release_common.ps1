$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

. (Join-Path $PSScriptRoot 'dropbox_release_common.ps1')

$script:listCalls = 0
$script:deletedPaths = [Collections.Generic.List[string]]::new()

function Invoke-RestMethod {
    param(
        [string]$Method,
        [string]$Uri,
        $Headers,
        [string]$ContentType,
        $Body
    )

    if ($Uri -eq 'https://api.dropboxapi.com/2/files/list_folder') {
        $script:listCalls++
        return [PSCustomObject]@{
            entries = @(
                [PSCustomObject]@{
                    '.tag' = 'file'
                    name = 'NinetyNineSellerSetup-1.0.0-1.exe'
                    path_display = '/NinetyNineSellerUpdates/releases/NinetyNineSellerSetup-1.0.0-1.exe'
                    server_modified = '2026-01-01T00:00:00Z'
                },
                [PSCustomObject]@{
                    '.tag' = 'file'
                    name = 'NinetyNineSellerSetup-1.0.1-2.exe'
                    path_display = '/NinetyNineSellerUpdates/releases/NinetyNineSellerSetup-1.0.1-2.exe'
                    server_modified = '2026-01-02T00:00:00Z'
                },
                [PSCustomObject]@{
                    '.tag' = 'file'
                    name = 'README.txt'
                    path_display = '/NinetyNineSellerUpdates/releases/README.txt'
                    server_modified = '2026-01-02T00:00:00Z'
                }
            )
            has_more = $true
            cursor = 'page-2'
        }
    }

    if ($Uri -eq 'https://api.dropboxapi.com/2/files/list_folder/continue') {
        $script:listCalls++
        return [PSCustomObject]@{
            entries = @(
                [PSCustomObject]@{
                    '.tag' = 'file'
                    name = 'NinetyNineSellerSetup-1.0.2-3.exe'
                    path_display = '/NinetyNineSellerUpdates/releases/NinetyNineSellerSetup-1.0.2-3.exe'
                    server_modified = '2026-01-03T00:00:00Z'
                },
                [PSCustomObject]@{
                    '.tag' = 'file'
                    name = 'NinetyNineSellerSetup-1.0.3-4.exe'
                    path_display = '/NinetyNineSellerUpdates/releases/NinetyNineSellerSetup-1.0.3-4.exe'
                    server_modified = '2026-01-04T00:00:00Z'
                }
            )
            has_more = $false
            cursor = $null
        }
    }

    if ($Uri -eq 'https://api.dropboxapi.com/2/files/delete_v2') {
        $parsedBody = $Body | ConvertFrom-Json
        $script:deletedPaths.Add([string]$parsedBody.path)
        return [PSCustomObject]@{
            metadata = [PSCustomObject]@{ path_display = $parsedBody.path }
        }
    }

    throw "Unexpected Dropbox endpoint in test: $Uri"
}

Remove-OldDropboxReleases `
    -AccessToken 'test-access-token' `
    -DropboxRoot '/NinetyNineSellerUpdates' `
    -Retain 3

$expectedDeletedPaths = @(
    '/NinetyNineSellerUpdates/releases/NinetyNineSellerSetup-1.0.0-1.exe',
    '/NinetyNineSellerUpdates/manifests/1.0.0-1.json'
)
if ($script:listCalls -ne 2) {
    throw "Expected two paged list calls, got $script:listCalls."
}
if ($script:deletedPaths.Count -ne $expectedDeletedPaths.Count) {
    throw "Expected $($expectedDeletedPaths.Count) delete calls, got $($script:deletedPaths.Count)."
}
for ($index = 0; $index -lt $expectedDeletedPaths.Count; $index++) {
    if ($script:deletedPaths[$index] -ne $expectedDeletedPaths[$index]) {
        throw "Unexpected deleted path at index ${index}: $($script:deletedPaths[$index])"
    }
}

$unsafePathRejected = $false
try {
    Remove-DropboxPath `
        -AccessToken 'test-access-token' `
        -DropboxRoot '/NinetyNineSellerUpdates' `
        -DropboxPath '/OtherApp/releases/file.exe' | Out-Null
}
catch {
    $unsafePathRejected = $true
}
if (-not $unsafePathRejected) {
    throw 'A Dropbox path outside the configured root was not rejected.'
}

Write-Host 'Dropbox release retention tests passed.' -ForegroundColor Green
