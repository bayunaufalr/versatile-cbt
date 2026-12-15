$ErrorActionPreference = "Stop"

$studentApp = Split-Path -Parent $PSScriptRoot
$androidDir = Join-Path $studentApp "android"
$appDir = Join-Path $androidDir "app"
$keystore = Join-Path $appDir "versatile-release.jks"
$keyProperties = Join-Path $androidDir "key.properties"
$keytool = "D:\Aplikasi\Temurin\bin\keytool.exe"

if (-not (Test-Path $keytool)) {
    $keytoolCommand = Get-Command keytool.exe -ErrorAction SilentlyContinue
    if ($keytoolCommand) { $keytool = $keytoolCommand.Source }
    else { throw "keytool.exe tidak ditemukan. Periksa instalasi Temurin Java 17." }
}
if (Test-Path $keystore) {
    throw "Keystore sudah ada: $keystore. Jangan menimpanya. Gunakan keystore yang sama untuk semua rilis Versatile CBT."
}
New-Item -ItemType Directory -Force -Path $appDir | Out-Null

Write-Host "Buat keystore permanen Versatile CBT. Simpan password dengan aman." -ForegroundColor Cyan
$storePasswordSecure = Read-Host "Password keystore (minimal 16 karakter, huruf dan angka)" -AsSecureString
$keyPasswordSecure = Read-Host "Password key (minimal 16 karakter, huruf dan angka)" -AsSecureString
$storePassword = [System.Net.NetworkCredential]::new("", $storePasswordSecure).Password
$keyPassword = [System.Net.NetworkCredential]::new("", $keyPasswordSecure).Password
$passwordPattern = '^[A-Za-z0-9]{16,}$'
if ($storePassword -notmatch $passwordPattern -or $keyPassword -notmatch $passwordPattern) {
    throw "Gunakan password minimal 16 karakter dan hanya huruf A-Z, a-z, serta angka 0-9."
}

& $keytool -genkeypair -v -keystore $keystore -alias versatile-release -keyalg RSA -keysize 2048 -validity 10000 -storepass $storePassword -keypass $keyPassword -dname "CN=Versatile CBT, OU=Education Software, O=Versatile CBT, L=Indonesia, ST=Indonesia, C=ID"
if ($LASTEXITCODE -ne 0) { throw "Pembuatan keystore gagal." }

@(
    "storeFile=app/versatile-release.jks",
    "storePassword=$storePassword",
    "keyAlias=versatile-release",
    "keyPassword=$keyPassword"
) | Set-Content -Encoding ASCII $keyProperties

$base64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($keystore))
Set-Clipboard -Value $base64
Write-Host "Keystore dibuat di: $keystore" -ForegroundColor Green
Write-Host "key.properties dibuat di: $keyProperties" -ForegroundColor Green
Write-Host "Base64 keystore sudah disalin ke Clipboard." -ForegroundColor Green
Write-Host "Tambahkan GitHub Actions Secrets pada Repository > Settings > Secrets and variables > Actions:" -ForegroundColor Yellow
Write-Host "VERSATILE_KEYSTORE_BASE64 = isi Clipboard" -ForegroundColor Yellow
Write-Host "VERSATILE_KEYSTORE_PASSWORD = password keystore" -ForegroundColor Yellow
Write-Host "VERSATILE_KEY_ALIAS = versatile-release" -ForegroundColor Yellow
Write-Host "VERSATILE_KEY_PASSWORD = password key" -ForegroundColor Yellow
Write-Host "PENTING: backup JKS dan password secara aman. Jangan commit atau bagikan." -ForegroundColor Red
