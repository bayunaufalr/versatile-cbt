import 'package:flutter/material.dart';

import '../app_version.dart';
import '../services/app_version_service.dart';

/// Status yang dibaca tombol keluar pada bar bawah.
final ValueNotifier<bool> appVersionGateBlocked = ValueNotifier<bool>(true);

class AppVersionGate extends StatefulWidget {
  const AppVersionGate({super.key, required this.child});

  final Widget child;

  @override
  State<AppVersionGate> createState() => _AppVersionGateState();
}

class _AppVersionGateState extends State<AppVersionGate>
    with WidgetsBindingObserver {
  late Future<AppVersionInfo> _versionFuture;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _versionFuture = AppVersionService.fetchLatest();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _retry();
    }
  }

  void _retry() {
    if (!mounted) return;
    setState(() {
      _versionFuture = AppVersionService.fetchLatest();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AppVersionInfo>(
      future: _versionFuture,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final latest = snapshot.data;
        final allowed = !loading &&
            !snapshot.hasError &&
            latest != null &&
            latest.isLatest;
        final shouldBlock = !allowed;
        if (appVersionGateBlocked.value != shouldBlock) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && appVersionGateBlocked.value != shouldBlock) {
              appVersionGateBlocked.value = shouldBlock;
            }
          });
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            AbsorbPointer(
              absorbing: !allowed,
              child: widget.child,
            ),
            if (loading)
              const Positioned.fill(
                child: Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (!allowed)
              Positioned.fill(
                child: _VersionMessage(
                  title: snapshot.hasError || latest == null
                      ? 'Tidak dapat memeriksa versi aplikasi'
                      : 'Aplikasi perlu diperbarui',
                  message: snapshot.hasError || latest == null
                      ? 'Pastikan perangkat terhubung ke internet. Aplikasi tidak '
                          'dapat dibuka sebelum versi terbaru berhasil diverifikasi.'
                      : 'Versi terpasang: ${AppVersion.versionName} '
                          '(build ${AppVersion.buildNumber}).\n'
                          'Versi terbaru: ${latest.latestVersion} '
                          '(build ${latest.latestBuildNumber}).'
                          '${latest.releaseNotes.trim().isEmpty ? '' : '\n\n${latest.releaseNotes.trim()}'}\n\n'
                          'Hubungi admin sekolah untuk mendapatkan APK terbaru.',
                  buttonText: snapshot.hasError || latest == null
                      ? 'Coba lagi'
                      : 'Periksa lagi',
                  onPressed: _retry,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _VersionMessage extends StatelessWidget {
  const _VersionMessage({
    required this.title,
    required this.message,
    required this.buttonText,
    required this.onPressed,
  });

  final String title;
  final String message;
  final String buttonText;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.system_update_alt,
                    size: 54,
                    color: Color(0xFF2878C8),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(height: 1.5, color: Colors.black87),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: onPressed,
                      child: Text(buttonText),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
