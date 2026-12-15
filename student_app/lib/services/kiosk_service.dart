import 'package:kiosk_mode/kiosk_mode.dart';

class KioskService {
  static Future<bool> requestStart() async {
    try {
      await startKioskMode();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return await getKioskMode() == KioskMode.enabled;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await stopKioskMode();
    } catch (_) {
      // Tidak semua perangkat mengizinkan aplikasi menghentikan mode ini.
    }
  }
}
