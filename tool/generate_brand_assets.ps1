param(
    [string]$MobileSource = 'C:\Users\rlaal\Downloads\brand-banner-mobile.jpg',
    [string]$WideSource = 'C:\Users\rlaal\Downloads\brand-banner-wide.png',
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Drawing

function Get-ContentBounds {
    param([Parameter(Mandatory = $true)][Drawing.Image]$Image)

    $sampleWidth = [Math]::Min(512, $Image.Width)
    $sampleHeight = [Math]::Max(
        1,
        [int][Math]::Round($Image.Height * ($sampleWidth / [double]$Image.Width))
    )
    $sample = [Drawing.Bitmap]::new($sampleWidth, $sampleHeight)
    $graphics = [Drawing.Graphics]::FromImage($sample)
    try {
        $graphics.DrawImage($Image, 0, 0, $sampleWidth, $sampleHeight)
    }
    finally {
        $graphics.Dispose()
    }

    try {
        $left = $sampleWidth
        $top = $sampleHeight
        $right = -1
        $bottom = -1
        for ($y = 0; $y -lt $sampleHeight; $y++) {
            for ($x = 0; $x -lt $sampleWidth; $x++) {
                $pixel = $sample.GetPixel($x, $y)
                $light = [Math]::Max($pixel.R, [Math]::Max($pixel.G, $pixel.B))
                if ($pixel.A -ge 16 -and $light -ge 38) {
                    if ($x -lt $left) { $left = $x }
                    if ($x -gt $right) { $right = $x }
                    if ($y -lt $top) { $top = $y }
                    if ($y -gt $bottom) { $bottom = $y }
                }
            }
        }
        if ($right -lt $left -or $bottom -lt $top) {
            return [Drawing.Rectangle]::new(0, 0, $Image.Width, $Image.Height)
        }
        $scaleX = $Image.Width / [double]$sampleWidth
        $scaleY = $Image.Height / [double]$sampleHeight
        $sourceLeft = [int][Math]::Floor($left * $scaleX)
        $sourceTop = [int][Math]::Floor($top * $scaleY)
        $sourceRight = [int][Math]::Ceiling(($right + 1) * $scaleX)
        $sourceBottom = [int][Math]::Ceiling(($bottom + 1) * $scaleY)
        $paddingX = [int][Math]::Round(($sourceRight - $sourceLeft) * 0.04)
        $paddingY = [int][Math]::Round(($sourceBottom - $sourceTop) * 0.04)
        $sourceLeft = [Math]::Max(0, $sourceLeft - $paddingX)
        $sourceTop = [Math]::Max(0, $sourceTop - $paddingY)
        $sourceRight = [Math]::Min($Image.Width, $sourceRight + $paddingX)
        $sourceBottom = [Math]::Min($Image.Height, $sourceBottom + $paddingY)
        return [Drawing.Rectangle]::new(
            $sourceLeft,
            $sourceTop,
            $sourceRight - $sourceLeft,
            $sourceBottom - $sourceTop
        )
    }
    finally {
        $sample.Dispose()
    }
}

function New-FittedBrandBitmap {
    param(
        [Parameter(Mandatory = $true)][Drawing.Image]$Image,
        [Parameter(Mandatory = $true)][Drawing.Rectangle]$SourceBounds,
        [Parameter(Mandatory = $true)][int]$Width,
        [Parameter(Mandatory = $true)][int]$Height,
        [double]$PaddingFraction = 0.06
    )

    $result = [Drawing.Bitmap]::new(
        $Width,
        $Height,
        [Drawing.Imaging.PixelFormat]::Format32bppArgb
    )
    $graphics = [Drawing.Graphics]::FromImage($result)
    try {
        $graphics.Clear([Drawing.Color]::Black)
        $graphics.CompositingQuality = [Drawing.Drawing2D.CompositingQuality]::HighQuality
        $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::HighQuality
        $availableWidth = $Width * (1 - (2 * $PaddingFraction))
        $availableHeight = $Height * (1 - (2 * $PaddingFraction))
        $scale = [Math]::Min(
            $availableWidth / $SourceBounds.Width,
            $availableHeight / $SourceBounds.Height
        )
        $destinationWidth = [Math]::Max(1, [int][Math]::Round($SourceBounds.Width * $scale))
        $destinationHeight = [Math]::Max(1, [int][Math]::Round($SourceBounds.Height * $scale))
        $destination = [Drawing.Rectangle]::new(
            [int](($Width - $destinationWidth) / 2),
            [int](($Height - $destinationHeight) / 2),
            $destinationWidth,
            $destinationHeight
        )
        $graphics.DrawImage(
            $Image,
            $destination,
            $SourceBounds.X,
            $SourceBounds.Y,
            $SourceBounds.Width,
            $SourceBounds.Height,
            [Drawing.GraphicsUnit]::Pixel
        )
    }
    finally {
        $graphics.Dispose()
    }
    return $result
}

function Write-MultiResolutionIcon {
    param(
        [Parameter(Mandatory = $true)][Drawing.Image]$Source,
        [Parameter(Mandatory = $true)][string]$Path
    )

    $sizes = @(16, 20, 24, 32, 40, 48, 64, 128, 256)
    $payloads = New-Object Collections.Generic.List[byte[]]
    foreach ($size in $sizes) {
        $bitmap = [Drawing.Bitmap]::new(
            $size,
            $size,
            [Drawing.Imaging.PixelFormat]::Format32bppArgb
        )
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.Clear([Drawing.Color]::Black)
            $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $graphics.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $graphics.DrawImage($Source, 0, 0, $size, $size)
        }
        finally {
            $graphics.Dispose()
        }
        $memory = [IO.MemoryStream]::new()
        try {
            $bitmap.Save($memory, [Drawing.Imaging.ImageFormat]::Png)
            $payloads.Add($memory.ToArray())
        }
        finally {
            $memory.Dispose()
            $bitmap.Dispose()
        }
    }

    $stream = [IO.File]::Open($Path, [IO.FileMode]::Create)
    $writer = [IO.BinaryWriter]::new($stream)
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$sizes.Count)
        $offset = 6 + (16 * $sizes.Count)
        for ($index = 0; $index -lt $sizes.Count; $index++) {
            $size = $sizes[$index]
            $encodedSize = if ($size -eq 256) { 0 } else { $size }
            $writer.Write([byte]$encodedSize)
            $writer.Write([byte]$encodedSize)
            $writer.Write([byte]0)
            $writer.Write([byte]0)
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$payloads[$index].Length)
            $writer.Write([uint32]$offset)
            $offset += $payloads[$index].Length
        }
        foreach ($payload in $payloads) {
            $writer.Write($payload)
        }
    }
    finally {
        $writer.Dispose()
        $stream.Dispose()
    }
}

foreach ($source in @($MobileSource, $WideSource)) {
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Brand source image was not found: $source"
    }
}

$resolvedRoot = [IO.Path]::GetFullPath($ProjectRoot)
$assetDirectory = Join-Path $resolvedRoot 'assets\branding'
$iconDirectory = Join-Path $resolvedRoot 'windows\runner\resources'
New-Item -ItemType Directory -Path $assetDirectory -Force | Out-Null

[IO.File]::Copy($MobileSource, (Join-Path $assetDirectory 'brand-banner-mobile.jpg'), $true)
[IO.File]::Copy($WideSource, (Join-Path $assetDirectory 'brand-banner-wide.png'), $true)

$wideImage = [Drawing.Image]::FromFile($WideSource)
try {
    $wideBounds = Get-ContentBounds -Image $wideImage
    # The desktop banner uses the top NINETY wordmark and underline from the
    # supplied wide artwork. Keeping this crop wide makes it readable in the
    # compact application header without redrawing or changing the brand.
    $bannerBounds = [Drawing.Rectangle]::new(
        $wideBounds.X,
        $wideBounds.Y,
        $wideBounds.Width,
        [Math]::Max(1, [int][Math]::Round($wideBounds.Height * 0.36))
    )
    $banner = New-FittedBrandBitmap `
        -Image $wideImage `
        -SourceBounds $bannerBounds `
        -Width 1200 `
        -Height 320 `
        -PaddingFraction 0.025
    try {
        $banner.Save(
            (Join-Path $assetDirectory 'brand-banner.png'),
            [Drawing.Imaging.ImageFormat]::Png
        )
    }
    finally {
        $banner.Dispose()
    }
}
finally {
    $wideImage.Dispose()
}

$mobileImage = [Drawing.Image]::FromFile($MobileSource)
try {
    $mobileBounds = Get-ContentBounds -Image $mobileImage
    $appIcon = New-FittedBrandBitmap `
        -Image $mobileImage `
        -SourceBounds $mobileBounds `
        -Width 1024 `
        -Height 1024 `
        -PaddingFraction 0.055
    try {
        $appIcon.Save(
            (Join-Path $assetDirectory 'app-icon.png'),
            [Drawing.Imaging.ImageFormat]::Png
        )
        Write-MultiResolutionIcon `
            -Source $appIcon `
            -Path (Join-Path $iconDirectory 'app_icon.ico')
    }
    finally {
        $appIcon.Dispose()
    }
}
finally {
    $mobileImage.Dispose()
}

Write-Host "Brand assets generated in $assetDirectory" -ForegroundColor Green
