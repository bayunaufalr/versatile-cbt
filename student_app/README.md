# Versatile CBT Android

Aplikasi Android Versatile CBT untuk peserta ujian, guru, dan administrator.

- Nama produk yang ditampilkan: Versatile CBT.
- Login menggunakan kode sekolah, email, dan password.
- Satu APK dapat dipakai oleh banyak sekolah yang terdaftar pada backend Firebase yang sama.
- Role dan kode sekolah ditentukan oleh dokumen `users/{uid}`.
- `applicationId` teknis lama dipertahankan agar pembaruan aplikasi yang sudah terpasang tidak diputus.

Jalankan `flutter pub get`, `flutter analyze`, dan `flutter test` sebelum membuat rilis. Rilis harus menggunakan keystore permanen yang sama.
