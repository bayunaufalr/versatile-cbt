import 'package:cloud_firestore/cloud_firestore.dart';

import '../app_version.dart';

class AppVersionInfo {
  const AppVersionInfo({
    required this.latestVersion,
    required this.latestBuildNumber,
    this.releaseNotes = '',
  });

  final String latestVersion;
  final int latestBuildNumber;
  final String releaseNotes;

  bool get isLatest => AppVersion.matchesRemote(
        latestVersion: latestVersion,
        latestBuildNumber: latestBuildNumber,
      );
}

class AppVersionService {
  AppVersionService._();

  static Future<AppVersionInfo> fetchLatest() async {
    final snapshot = await FirebaseFirestore.instance
        .collection('appConfig')
        .doc('version')
        .get(const GetOptions(source: Source.server));

    final data = snapshot.data();
    if (!snapshot.exists || data == null) {
      throw StateError('Konfigurasi versi aplikasi belum tersedia.');
    }

    final latestVersion = data['latestVersion'];
    final latestBuildNumber = data['latestBuildNumber'];
    if (latestVersion is! String || latestBuildNumber is! num) {
      throw StateError('Konfigurasi versi aplikasi tidak valid.');
    }

    return AppVersionInfo(
      latestVersion: latestVersion,
      latestBuildNumber: latestBuildNumber.toInt(),
      releaseNotes: data['releaseNotes']?.toString() ?? '',
    );
  }

  static Future<void> ensureLatest() async {
    final latest = await fetchLatest();
    if (!latest.isLatest) {
      throw StateError(
        'Versi aplikasi ini sudah tidak berlaku. Silakan gunakan '
        'Versatile CBT ${latest.latestVersion} (build ${latest.latestBuildNumber}).',
      );
    }
  }
}
