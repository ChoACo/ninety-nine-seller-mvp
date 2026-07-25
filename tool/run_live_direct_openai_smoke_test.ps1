[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ImagePath,
    [switch]$SkipMarket
)

$ErrorActionPreference = 'Stop'

function Remove-TemporaryFile([string]$Path) {
    if ([System.IO.File]::Exists($Path)) {
        [System.IO.File]::Delete($Path)
    }
    if ([System.IO.File]::Exists($Path)) {
        throw "임시 파일을 제거하지 못했습니다: $Path"
    }
}

if (-not [System.IO.File]::Exists($ImagePath)) {
    throw "검수 사진을 찾을 수 없습니다: $ImagePath"
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$configPath = Join-Path $PSScriptRoot 'release_config.local.json'
$temporaryImage = Join-Path $env:TEMP 'ninety-nine-live-smoke.jpg'
$temporaryDefines = Join-Path $env:TEMP 'ninety-nine-live-smoke-defines.json'
$bstr = [IntPtr]::Zero
$testExitCode = 0

try {
    Add-Type -AssemblyName System.Drawing
    $source = [System.Drawing.Image]::FromFile($ImagePath)
    try {
        $ratio = [Math]::Min(1.0, 1200.0 / [Math]::Max($source.Width, $source.Height))
        $width = [Math]::Max(1, [int][Math]::Round($source.Width * $ratio))
        $height = [Math]::Max(1, [int][Math]::Round($source.Height * $ratio))
        $bitmap = New-Object System.Drawing.Bitmap $width, $height
        try {
            $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
            try {
                $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $graphics.DrawImage($source, 0, 0, $width, $height)
            }
            finally {
                $graphics.Dispose()
            }
            $encoder = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() |
                Where-Object { $_.MimeType -eq 'image/jpeg' }
            $parameters = New-Object System.Drawing.Imaging.EncoderParameters 1
            try {
                $parameters.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter(
                    [System.Drawing.Imaging.Encoder]::Quality,
                    [long]76
                )
                $bitmap.Save($temporaryImage, $encoder, $parameters)
            }
            finally {
                $parameters.Dispose()
            }
        }
        finally {
            $bitmap.Dispose()
        }
    }
    finally {
        $source.Dispose()
    }

    if ((Get-Item -LiteralPath $temporaryImage).Length -gt 614400) {
        throw '준비된 AI 검수 사진이 600KiB를 초과합니다.'
    }
    $config = Get-Content -Raw -LiteralPath $configPath | ConvertFrom-Json
    $secure = ConvertTo-SecureString -String ([string]$config.directOpenAi.apiKeyProtected)
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    $defines = [ordered]@{
        NINETY_NINE_OPENAI_KEY = $key
        NINETY_NINE_RECOGNITION_MODEL = [string]$config.directOpenAi.recognitionModel
        NINETY_NINE_RECOGNITION_REVIEW_MODEL = [string]$config.directOpenAi.recognitionReviewModel
        NINETY_NINE_MARKET_MODEL = [string]$config.directOpenAi.marketModel
        NINETY_NINE_SMOKE_IMAGE = $temporaryImage
        NINETY_NINE_SMOKE_SKIP_MARKET = $SkipMarket.IsPresent
    }
    [System.IO.File]::WriteAllText(
        $temporaryDefines,
        ($defines | ConvertTo-Json -Compress),
        [System.Text.UTF8Encoding]::new($false)
    )
    Push-Location $projectRoot
    try {
        & flutter test --dart-define-from-file=$temporaryDefines tool/live_direct_openai_smoke_test.dart
        $testExitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }
}
finally {
    if ($bstr -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
    Remove-TemporaryFile $temporaryDefines
    Remove-TemporaryFile $temporaryImage
}

if ($testExitCode -ne 0) {
    exit $testExitCode
}
