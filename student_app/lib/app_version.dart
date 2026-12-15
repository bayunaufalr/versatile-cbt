/// Versi yang tertanam di dalam APK.
///
/// Setiap rilis wajib menaikkan buildNumber dan memperbarui versi di
/// pubspec.yaml serta dokumen Firestore appConfig/version.
class AppVersion {
  AppVersion._();

  static const String versionName = '2.3.0';
  static const int buildNumber = 26;

  static bool matchesRemote({
    required String latestVersion,
    required int latestBuildNumber,
  }) {
    return versionName == latestVersion && buildNumber == latestBuildNumber;
  }
}
