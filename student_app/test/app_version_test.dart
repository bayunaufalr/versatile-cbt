import 'package:flutter_test/flutter_test.dart';

import 'package:versatile_cbt/app_version.dart';

void main() {
  test(
    'Aplikasi hanya cocok dengan versi dan build terbaru yang sama persis',
    () {
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 39),
        isTrue,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 38),
        isFalse,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 37),
        isFalse,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.0', latestBuildNumber: 36),
        isFalse,
      );
      expect(
        AppVersion.matchesRemote(latestVersion: '2.3.1', latestBuildNumber: 38),
        isFalse,
      );
    },
  );
}
