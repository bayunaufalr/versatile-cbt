import 'package:flutter_test/flutter_test.dart';

import 'package:versatile_cbt/app_version.dart';

void main() {
  test(
    'Aplikasi hanya cocok dengan versi dan build terbaru yang sama persis',
    () {
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 36),
        isTrue,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 35),
        isFalse,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 34),
        isFalse,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.1', latestBuildNumber: 36),
        isFalse,
      );
    },
  );
}
