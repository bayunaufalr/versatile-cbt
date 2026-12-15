$ErrorActionPreference = "Stop"

# Sesuaikan lokasi Flutter apabila instalasi berada di folder lain.
$Flutter = "D:\Aplikasi\flutterapk\src\flutter\bin\flutter.bat"

if (-not (Test-Path $Flutter)) {
    $Flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
}

if (-not $Flutter) {
    throw "Flutter tidak ditemukan. Periksa lokasi Flutter atau tambahkan Flutter ke PATH."
}

Set-Location $PSScriptRoot

if (-not (Test-Path (Join-Path $PSScriptRoot "android"))) {
    Write-Host "Membuat konfigurasi Android Flutter..."
    & $Flutter create --platforms=android --org=com.versatile --project-name=versatile_cbt .
    if ($LASTEXITCODE -ne 0) { throw "Flutter gagal membuat konfigurasi Android." }
}

Write-Host "Mengambil dependensi..."
& $Flutter pub get
if ($LASTEXITCODE -ne 0) { throw "flutter pub get gagal." }

Write-Host "Memeriksa source code..."
& $Flutter analyze
if ($LASTEXITCODE -ne 0) { throw "flutter analyze menemukan masalah." }

Write-Host "Setup selesai. Untuk membuat APK, jalankan: flutter build apk --release"
