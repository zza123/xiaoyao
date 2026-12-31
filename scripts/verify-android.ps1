$ErrorActionPreference = 'Stop'
$workspace = Join-Path $env:LOCALAPPDATA 'XiaoyaoDevPath'
if ((Get-Item -LiteralPath $workspace).Target -ne (Resolve-Path "$PSScriptRoot\..").Path) { throw 'Wrong project' }
$env:JAVA_HOME = "$workspace\.tools\jdk"
$tools = "$workspace\.tools\android\build-tools\36.0.0"
$apk = "$workspace\app\build\app\outputs\apk\release\app-release.apk"
if (!(Test-Path $apk)) { $apk = "$workspace\app\build\app\outputs\flutter-apk\app-release.apk" }
if (!(Test-Path $apk)) { throw 'No APK' }
& "$tools\apksigner.bat" verify --verbose $apk
if ($LASTEXITCODE) { throw 'Signature verification failed' }
$badging = & "$tools\aapt2.exe" dump badging $apk
if ($LASTEXITCODE) { throw 'Package metadata unavailable' }
$badging | Select-String "^(package:|native-code:|sdkVersion:|targetSdkVersion:|uses-permission:|application-label:|launchable-activity:)"
if (!($badging -match 'arm64-v8a')) { throw 'Missing ARM64 libraries' }
if ($badging -match 'android.permission.INTERNET') {throw 'Unexpected Internet permission'}
$manifest = & "$tools\aapt2.exe" dump xmltree $apk --file AndroidManifest.xml
if ($LASTEXITCODE) { throw 'Manifest inspection failed' }
$manifest | Select-String 'ScheduledNotification|google.android.gms|BOOT_COMPLETED'
if (!($manifest -match 'ScheduledNotificationBootReceiver')) { throw 'Missing receiver' }
if (!($manifest -match 'TodayWidget')) { throw 'Missing home widget' }
if (!($manifest -match 'androidx.core.content.FileProvider')) { throw 'Missing camera file provider' }
$zip = [IO.Compression.ZipFile]::OpenRead($apk)
try {
    $zip.Entries | Where-Object FullName -like 'lib/*' | Select-Object -ExpandProperty FullName
    if (!($zip.Entries.FullName -match 'arm64-v8a/libsqlcipher.so')) { throw 'Missing SQLCipher' }
    if (!($zip.Entries.FullName -match 'arm64-v8a/libapp.so')) { throw 'Missing AOT' }
    if (!($zip.Entries.FullName -match 'arm64-v8a/libflutter.so')) { throw 'Missing engine' }
    foreach ($lib in 'tesseract','leptonica','jpeg','pngx') {
        if (!$zip.GetEntry("lib/arm64-v8a/lib$lib.so")) { throw "Missing OCR library $lib" }
    }
    $model = $zip.GetEntry('assets/ocr/chi_sim.traineddata')
    if (!$model) { throw 'Missing Chinese model' }
    $stream = $model.Open()
    try {
        if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne 'A5FCB6F0DB1E1D6D8522F39DB4E848F05984669172E584E8D76B6B3141E1F730') { throw 'OCR model mismatch' }
    } finally { $stream.Dispose() }
} finally { $zip.Dispose() }
$version = ((Get-Content "$workspace\app\pubspec.yaml" | Select-String '^version: ').Line -split ' ')[1].Split('+')[0]
if (!($badging -match "versionName='$([regex]::Escape($version))'")) { throw 'Unexpected package version' }
$out = "$workspace\releases\xiaoyao-$version-arm64.apk"
Copy-Item -LiteralPath $apk -Destination $out
$hash = (Get-FileHash -LiteralPath $out).Hash
"$hash  $(Split-Path -Leaf $out)" | Set-Content "$out.sha256" -Encoding ascii
Get-Item $out | Format-Table Name,Length
$hash

