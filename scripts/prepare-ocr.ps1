# PowerShell 7. Run before building Android from a clean checkout.
$ErrorActionPreference = 'Stop'
$base = Join-Path $PSScriptRoot '../app/android/app'
function Get-VerifiedDependency([string]$RelativePath, [string]$Uri, [string]$Digest) {
    $target = Join-Path $base $RelativePath
    if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target).Hash -eq $Digest) {
        Write-Host "Verified $RelativePath"
        return
    }
    New-Item -ItemType Directory -Path (Split-Path $target) -Force | Out-Null
    $temp = "$target.download"
    $curl = Get-Command curl -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($curl) {
        & $curl.Source --fail --location --silent --show-error --connect-timeout 15 --max-time 120 --retry 2 --output $temp $Uri
        if ($LASTEXITCODE) { throw "Could not download $RelativePath" }
    } else {
        Invoke-WebRequest -Uri $Uri -OutFile $temp -TimeoutSec 120 -MaximumRetryCount 2
    }
    if ((Get-FileHash -LiteralPath $temp).Hash -ne $Digest) { throw "Unexpected SHA-256 for $RelativePath" }
    Move-Item -LiteralPath $temp -Destination $target -Force
    Write-Host "Installed $RelativePath"
}
Get-VerifiedDependency 'libs/tesseract4android-4.9.0.aar' 'https://jitpack.io/cz/adaptech/tesseract4android/tesseract4android/4.9.0/tesseract4android-4.9.0.aar' 'BCE5D6413A1A5AE3D7240033FBBC851BA3217D0A08D9769400E17A077F42CB2A'
Get-VerifiedDependency 'src/main/assets/ocr/chi_sim.traineddata' 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/chi_sim.traineddata' 'A5FCB6F0DB1E1D6D8522F39DB4E848F05984669172E584E8D76B6B3141E1F730'
Get-VerifiedDependency 'src/main/assets/ocr/LICENSE' 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/LICENSE' 'CFC7749B96F63BD31C3C42B5C471BF756814053E847C10F3EB003417BC523D30'
