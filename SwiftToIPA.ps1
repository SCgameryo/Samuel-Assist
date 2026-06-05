# ============================================================
# Swift to IPA – Full script (copy everything below)
# ============================================================

$sdkDir = "C:\Users\Samuel\Desktop\project assist\iPhoneOS18.5.sdk"
$projectDir = "C:\Users\Samuel\Desktop\project assist"

Write-Host "Building Swift for iOS..." -ForegroundColor Cyan

$mainSwift = Join-Path $projectDir "main.swift"
$outputExe = Join-Path $env:TEMP "SamuelAssist"

# Check if main.swift exists
if (-not (Test-Path $mainSwift)) {
    Write-Host "main.swift not found at $mainSwift" -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit
}

# Build command with frameworks
$buildCmd = "swiftc -target arm64-apple-ios -sdk `"$sdkDir`" -framework UIKit -framework Foundation -o `"$outputExe`" `"$mainSwift`""
Write-Host "Running: $buildCmd" -ForegroundColor Gray

try {
    $result = Invoke-Expression $buildCmd 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Build failed with output:" -ForegroundColor Red
        Write-Host $result -ForegroundColor Red
        Read-Host "Press Enter to exit"
        exit
    }
} catch {
    Write-Host "Exception: $_" -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit
}

Write-Host "Compilation successful." -ForegroundColor Green

# Create iOS .app bundle
$appName = "SamuelAssist"
$appDir = Join-Path $projectDir "$appName.app"
if (Test-Path $appDir) { Remove-Item $appDir -Recurse -Force }
New-Item -ItemType Directory -Path $appDir -Force | Out-Null

# Copy executable
$exeDest = Join-Path $appDir $appName
Copy-Item $outputExe -Destination $exeDest -Force

# Create Info.plist
$infoPlist = @'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>SamuelAssist</string>
    <key>CFBundleIdentifier</key>
    <string>com.samuel.assist</string>
    <key>CFBundleName</key>
    <string>SamuelAssist</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>MinimumOSVersion</key>
    <string>15.0</string>
    <key>UIDeviceFamily</key>
    <array><integer>1</integer><integer>2</integer></array>
</dict>
</plist>
'@
$infoPlistPath = Join-Path $appDir "Info.plist"
$infoPlist | Out-File -FilePath $infoPlistPath -Encoding utf8

# Pseudo-sign with ldid
$ldid = Join-Path $env:LOCALAPPDATA "Swift2IPA\ldid.exe"
if (-not (Test-Path $ldid)) {
    Write-Host "Downloading ldid..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus-5/ldid.exe" -OutFile $ldid -UseBasicParsing
}
& $ldid -S "`"$exeDest`""
if ($LASTEXITCODE -ne 0) { Write-Host "ldid warning – continuing" -ForegroundColor Yellow }

# Package as IPA
$tempDir = Join-Path $env:TEMP ([Guid]::NewGuid().ToString())
$payloadDir = Join-Path $tempDir "Payload"
New-Item -ItemType Directory -Path $payloadDir -Force | Out-Null
Copy-Item -Path $appDir -Destination (Join-Path $payloadDir $appName) -Recurse -Force

$ipaPath = Join-Path $projectDir "output.ipa"
Compress-Archive -Path (Join-Path $payloadDir "*") -DestinationPath $ipaPath -Force
Remove-Item $tempDir -Recurse -Force

Write-Host "`n✅ IPA created: $ipaPath" -ForegroundColor Green
Write-Host "⚠️  Pseudo-signed – runs only on jailbroken devices with AppSync Unified." -ForegroundColor Yellow
Read-Host "Press Enter to exit"