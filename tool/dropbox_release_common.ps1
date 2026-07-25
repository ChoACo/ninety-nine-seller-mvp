Set-StrictMode -Version Latest

$script:consoleUtf8Encoding = [Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $script:consoleUtf8Encoding
[Console]::OutputEncoding = $script:consoleUtf8Encoding
$OutputEncoding = $script:consoleUtf8Encoding

function ConvertFrom-ProtectedText {
    param([Parameter(Mandatory = $true)][string]$ProtectedText)

    $secureValue = ConvertTo-SecureString -String $ProtectedText
    $valuePointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureValue)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($valuePointer)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($valuePointer)
    }
}

function ConvertTo-ProtectedText {
    param([Parameter(Mandatory = $true)][Security.SecureString]$SecureValue)

    return ConvertFrom-SecureString -SecureString $SecureValue
}

function Write-Utf8JsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Value,
        [int]$Depth = 8
    )

    $json = $Value | ConvertTo-Json -Depth $Depth
    $encoding = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($Path, $json, $encoding)
}

function Get-DropboxAccessToken {
    param([Parameter(Mandatory = $true)]$Config)

    $refreshToken = if (
        $Config.PSObject.Properties.Name -contains 'refreshToken' -and
        -not [string]::IsNullOrWhiteSpace([string]$Config.refreshToken)
    ) {
        [string]$Config.refreshToken
    }
    elseif (
        $Config.PSObject.Properties.Name -contains 'refreshTokenProtected' -and
        -not [string]::IsNullOrWhiteSpace([string]$Config.refreshTokenProtected)
    ) {
        ConvertFrom-ProtectedText -ProtectedText ([string]$Config.refreshTokenProtected)
    }
    else {
        throw 'Dropbox refresh token이 설정되지 않았습니다.'
    }
    try {
        $tokenBody = @{
            grant_type = 'refresh_token'
            refresh_token = $refreshToken
            client_id = [string]$Config.appKey
        }
        $response = Invoke-RestMethod `
            -Method Post `
            -Uri 'https://api.dropboxapi.com/oauth2/token' `
            -ContentType 'application/x-www-form-urlencoded' `
            -Body $tokenBody
        if ([string]::IsNullOrWhiteSpace([string]$response.access_token)) {
            throw 'Dropbox 단기 액세스 토큰을 받지 못했습니다.'
        }
        return [string]$response.access_token
    }
    finally {
        $refreshToken = $null
    }
}

function Send-DropboxFile {
    param(
        [Parameter(Mandatory = $true)][string]$AccessToken,
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DropboxPath
    )

    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        throw "업로드할 파일을 찾지 못했습니다: $SourcePath"
    }
    $dropboxArgument = @{
        path = $DropboxPath
        mode = 'overwrite'
        autorename = $false
        mute = $false
        strict_conflict = $false
    } | ConvertTo-Json -Compress
    return Invoke-RestMethod `
        -Method Post `
        -Uri 'https://content.dropboxapi.com/2/files/upload' `
        -Headers @{
            Authorization = "Bearer $AccessToken"
            'Dropbox-API-Arg' = $dropboxArgument
        } `
        -ContentType 'application/octet-stream' `
        -InFile $SourcePath
}

function Get-DropboxFolderEntries {
    param(
        [Parameter(Mandatory = $true)][string]$AccessToken,
        [Parameter(Mandatory = $true)][string]$DropboxPath
    )

    $headers = @{ Authorization = "Bearer $AccessToken" }
    $response = Invoke-RestMethod `
        -Method Post `
        -Uri 'https://api.dropboxapi.com/2/files/list_folder' `
        -Headers $headers `
        -ContentType 'application/json' `
        -Body (@{
            path = $DropboxPath
            recursive = $false
            include_deleted = $false
            include_non_downloadable_files = $false
        } | ConvertTo-Json -Compress)
    $entries = @($response.entries)

    while ([bool]$response.has_more) {
        if ([string]::IsNullOrWhiteSpace([string]$response.cursor)) {
            throw "Dropbox 폴더 목록의 다음 페이지 커서가 없습니다: $DropboxPath"
        }
        $response = Invoke-RestMethod `
            -Method Post `
            -Uri 'https://api.dropboxapi.com/2/files/list_folder/continue' `
            -Headers $headers `
            -ContentType 'application/json' `
            -Body (@{ cursor = [string]$response.cursor } | ConvertTo-Json -Compress)
        $entries += @($response.entries)
    }
    return @($entries)
}

function Remove-DropboxPath {
    param(
        [Parameter(Mandatory = $true)][string]$AccessToken,
        [Parameter(Mandatory = $true)][string]$DropboxRoot,
        [Parameter(Mandatory = $true)][string]$DropboxPath
    )

    Assert-SafeDropboxRoot -DropboxRoot $DropboxRoot
    $normalizedRoot = $DropboxRoot.TrimEnd('/')
    if ($DropboxPath.Contains('..') -or
        -not $DropboxPath.StartsWith(
            $normalizedRoot + '/',
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Dropbox 배포 루트 밖의 경로는 삭제할 수 없습니다: $DropboxPath"
    }

    return Invoke-RestMethod `
        -Method Post `
        -Uri 'https://api.dropboxapi.com/2/files/delete_v2' `
        -Headers @{ Authorization = "Bearer $AccessToken" } `
        -ContentType 'application/json' `
        -Body (@{ path = $DropboxPath } | ConvertTo-Json -Compress)
}

function Remove-OldDropboxReleases {
    param(
        [Parameter(Mandatory = $true)][string]$AccessToken,
        [Parameter(Mandatory = $true)][string]$DropboxRoot,
        [ValidateRange(1, 20)][int]$Retain = 3
    )

    Assert-SafeDropboxRoot -DropboxRoot $DropboxRoot
    $releaseDirectory = "$DropboxRoot/releases"
    $releasePattern = '^NinetyNineSellerSetup-(?<version>\d+\.\d+\.\d+)-(?<build>\d+)\.exe$'
    $releases = @(
        Get-DropboxFolderEntries `
            -AccessToken $AccessToken `
            -DropboxPath $releaseDirectory |
            Where-Object {
                [string]$_.'.tag' -eq 'file' -and
                [string]$_.name -match $releasePattern
            } |
            ForEach-Object {
                if ([string]$_.name -notmatch $releasePattern) {
                    return
                }
                [PSCustomObject]@{
                    path = [string]$_.path_display
                    version = [string]$Matches.version
                    build = [long]$Matches.build
                    serverModified = [string]$_.server_modified
                }
            } |
            Sort-Object `
                @{ Expression = 'build'; Descending = $true },
                @{ Expression = 'serverModified'; Descending = $true }
    )

    foreach ($oldRelease in @($releases | Select-Object -Skip $Retain)) {
        Remove-DropboxPath `
            -AccessToken $AccessToken `
            -DropboxRoot $DropboxRoot `
            -DropboxPath ([string]$oldRelease.path) | Out-Null

        $manifestPath = "{0}/manifests/{1}-{2}.json" -f `
            $DropboxRoot, $oldRelease.version, $oldRelease.build
        try {
            Remove-DropboxPath `
                -AccessToken $AccessToken `
                -DropboxRoot $DropboxRoot `
                -DropboxPath $manifestPath | Out-Null
        }
        catch {
            Write-Warning "이전 버전 매니페스트 삭제를 건너뜁니다: $manifestPath ($($_.Exception.Message))"
        }
    }
}

function Get-DropboxSharedLink {
    param(
        [Parameter(Mandatory = $true)][string]$AccessToken,
        [Parameter(Mandatory = $true)][string]$DropboxPath
    )

    $headers = @{ Authorization = "Bearer $AccessToken" }
    $listResponse = Invoke-RestMethod `
        -Method Post `
        -Uri 'https://api.dropboxapi.com/2/sharing/list_shared_links' `
        -Headers $headers `
        -ContentType 'application/json' `
        -Body (@{ path = $DropboxPath; direct_only = $true } | ConvertTo-Json -Compress)
    if ($listResponse.links -and $listResponse.links.Count -gt 0) {
        return [string]$listResponse.links[0].url
    }

    $createResponse = Invoke-RestMethod `
        -Method Post `
        -Uri 'https://api.dropboxapi.com/2/sharing/create_shared_link_with_settings' `
        -Headers $headers `
        -ContentType 'application/json' `
        -Body (@{ path = $DropboxPath } | ConvertTo-Json -Compress)
    if ([string]::IsNullOrWhiteSpace([string]$createResponse.url)) {
        throw "Dropbox 공유 링크를 만들지 못했습니다: $DropboxPath"
    }
    return [string]$createResponse.url
}

function ConvertTo-DropboxDirectDownloadUrl {
    param([Parameter(Mandatory = $true)][string]$SharedUrl)

    $builder = New-Object UriBuilder($SharedUrl)
    $query = $builder.Query.TrimStart('?')
    $parts = @()
    if (-not [string]::IsNullOrWhiteSpace($query)) {
        $parts = @($query -split '&' | Where-Object { $_ -notmatch '^dl=' })
    }
    $parts += 'dl=1'
    $builder.Query = $parts -join '&'
    return $builder.Uri.AbsoluteUri
}

function Assert-SafeDropboxRoot {
    param([Parameter(Mandatory = $true)][string]$DropboxRoot)

    if (-not $DropboxRoot.StartsWith('/') -or
        $DropboxRoot.Contains('..') -or
        $DropboxRoot.EndsWith('/')) {
        throw 'Dropbox 배포 폴더는 /NinetyNineSellerUpdates 같은 절대 경로여야 합니다.'
    }
}

function Invoke-CheckedCommand {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [Parameter(Mandatory = $true)][string]$FailureMessage
    )

    $extension = [IO.Path]::GetExtension($FilePath)
    $fileName = [IO.Path]::GetFileName($FilePath)
    Write-Host "실행 시작: $fileName"
    if ($extension -in @('.bat', '.cmd')) {
        $quotedFilePath = '"' + $FilePath.Replace('"', '""') + '"'
        $quotedArguments = @($Arguments | ForEach-Object {
            '"' + $_.Replace('"', '""') + '"'
        })
        $commandLine = (@('call', $quotedFilePath) + $quotedArguments) -join ' '
        & $env:ComSpec /d /s /c $commandLine
        $exitCode = $LASTEXITCODE
    }
    elseif ($fileName.Equals('ISCC.exe', [StringComparison]::OrdinalIgnoreCase)) {
        $quotedArguments = @($Arguments | ForEach-Object {
            '"' + $_.Replace('"', '\"') + '"'
        })
        $process = Start-Process `
            -FilePath $FilePath `
            -ArgumentList $quotedArguments `
            -NoNewWindow `
            -Wait `
            -PassThru
        $exitCode = $process.ExitCode
    }
    else {
        & $FilePath @Arguments
        $exitCode = $LASTEXITCODE
    }
    Write-Host "실행 완료: $fileName (exitCode=$exitCode)"
    if ($exitCode -ne 0) {
        throw "$FailureMessage (exitCode=$exitCode)"
    }
}
