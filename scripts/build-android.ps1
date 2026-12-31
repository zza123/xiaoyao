[CmdletBinding()]
param([switch]$TestOnly)
$ErrorActionPreference = 'Stop'
$target = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$workspace = Join-Path $env:LOCALAPPDATA 'XiaoyaoDevPath'
if (!(Test-Path -LiteralPath $workspace)) {
    New-Item -ItemType Junction -Path $workspace -Target $target | Out-Null
}
if ((Get-Item -LiteralPath $workspace).Target -ne $target) { throw 'Unexpected project junction' }
$root = Join-Path $workspace '.tools'
$env:ANDROID_HOME = Join-Path $root 'android'
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
$env:GRADLE_USER_HOME = Join-Path $root 'gradle'
$env:JAVA_HOME = Join-Path $root 'jdk'
$env:JAVA_TOOL_OPTIONS = "-Djava.net.preferIPv4Stack=true -Djdk.net.unixdomain.tmpdir=$root\gradle\windows-build-temporary-files\local-interprocess-connections\java-nio"
$env:Path = "$root\stable\flutter\bin;$root\jdk\bin;$env:Path"
$env:CI = 'true'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
Push-Location (Join-Path $workspace 'app')
try {
    flutter pub get --offline
    if ($LASTEXITCODE) { throw 'Dependency resolution failed' }
    dart analyze
    if ($LASTEXITCODE) { throw 'Analysis failed' }
    flutter test --no-pub
    if ($LASTEXITCODE) { throw 'Test failed' }
    if ($TestOnly) { return }
    flutter build apk --no-pub --release --target-platform android-arm64
    if ($LASTEXITCODE) { throw 'Build failed' }
    & "$PSScriptRoot\verify-android.ps1"
} finally {
    Pop-Location
}

