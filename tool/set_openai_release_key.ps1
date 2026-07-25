param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'release_config.local.json'),
    [string]$RecognitionModel = 'gpt-5.6-sol',
    [string]$RecognitionReviewModel = '',
    [string]$MarketModel = 'gpt-5.6-sol'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'dropbox_release_common.ps1')

if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    throw "릴리스 설정 파일을 찾지 못했습니다: $ConfigPath"
}
if ([string]::IsNullOrWhiteSpace($RecognitionModel) -or
    [string]::IsNullOrWhiteSpace($MarketModel)) {
    throw '인식 모델과 시세 모델을 모두 입력해야 합니다.'
}
if ([string]::IsNullOrWhiteSpace($RecognitionReviewModel)) {
    $RecognitionReviewModel = $RecognitionModel
}

$secureKey = Read-Host 'OpenAI API key (입력 내용은 표시되지 않습니다)' -AsSecureString
$keyPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureKey)
try {
    $plainKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($keyPointer)
    if ([string]::IsNullOrWhiteSpace($plainKey) -or $plainKey.Trim().Length -lt 20) {
        throw 'OpenAI API key 형식을 확인해 주세요.'
    }
}
finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($keyPointer)
}

try {
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $directOpenAi = [pscustomobject]@{
        apiKeyProtected = ConvertTo-ProtectedText -SecureValue $secureKey
        recognitionModel = $RecognitionModel.Trim()
        recognitionReviewModel = $RecognitionReviewModel.Trim()
        marketModel = $MarketModel.Trim()
    }
    if ($config.PSObject.Properties.Name -contains 'directOpenAi') {
        $config.directOpenAi = $directOpenAi
    }
    else {
        $config | Add-Member -NotePropertyName 'directOpenAi' -NotePropertyValue $directOpenAi
    }
    Write-Utf8JsonFile -Path $ConfigPath -Value $config
    Write-Host 'OpenAI 키를 현재 Windows 사용자 DPAPI로 보호해 릴리스 설정에 저장했습니다.' -ForegroundColor Green
    Write-Host '다음 release.ps1 실행부터 이 키가 서명된 설치 파일에만 포함됩니다.' -ForegroundColor Green
}
finally {
    $plainKey = $null
    $secureKey = $null
}
