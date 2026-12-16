import 'package:flutter_test/flutter_test.dart';

import 'package:versatile_cbt/app_version.dart';

void main() {
  test(
    'Aplikasi hanya cocok dengan versi dan build terbaru yang sama persis',
    () {
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 30),
        isTrue,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 28),
        isFalse,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 27),
        isFalse,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.1', latestBuildNumber: 30),
        isFalse,
      );
    },
  );
}
