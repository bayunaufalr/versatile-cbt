import 'package:firebase_core/firebase_core.dart';

/// Konfigurasi diisi saat build melalui --dart-define.
/// Buat Firebase Project baru lalu simpan nilainya sebagai GitHub Actions Secrets
/// atau berikan melalui perintah flutter build lokal.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform => const FirebaseOptions(
        apiKey: String.fromEnvironment('VERSATILE_FIREBASE_API_KEY'),
        appId: String.fromEnvironment('VERSATILE_FIREBASE_APP_ID'),
        messagingSenderId: String.fromEnvironment(
          'VERSATILE_FIREBASE_MESSAGING_SENDER_ID',
        ),
        projectId: String.fromEnvironment('VERSATILE_FIREBASE_PROJECT_ID'),
      );
}
