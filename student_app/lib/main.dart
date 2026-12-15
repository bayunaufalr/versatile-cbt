import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kiosk_mode/kiosk_mode.dart';

import 'app_branding.dart';
import 'app_theme.dart';
import 'firebase_options.dart';
import 'screens/student_login_page.dart';
import 'widgets/app_version_gate.dart';
import 'widgets/blue_status_bar.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

Future<void> _requestApplicationExit() async {
  // Dialog yang dibuat dari Navigator berada di belakang layar gerbang versi.
  // Saat diblokir, tombol keluar harus langsung berfungsi.
  if (appVersionGateBlocked.value) {
    await SystemNavigator.pop();
    return;
  }
  var kioskIsEnabled = false;
  try {
    kioskIsEnabled = await getKioskMode() == KioskMode.enabled;
  } catch (_) {
    // Jika status tidak dapat diperiksa, dialog keluar tetap ditampilkan.
  }

  final currentContext = appNavigatorKey.currentContext;
  if (currentContext == null || !currentContext.mounted) return;

  final leave = await showDialog<bool>(
    context: currentContext,
    builder: (dialogContext) => AlertDialog(
      title: const Text(
        'Keluar dari Ujian?',
        textAlign: TextAlign.left,
        style: TextStyle(
          color: Colors.black,
          fontWeight: FontWeight.w800,
        ),
      ),
      content: const Text(
        'Apakah anda yakin ingin keluar dari aplikasi ujian?',
        textAlign: TextAlign.left,
        style: TextStyle(color: Colors.black),
      ),
      actionsAlignment: MainAxisAlignment.end,
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 20, 12),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          style: TextButton.styleFrom(foregroundColor: const Color(0xFF2E7D32)),
          child: const Text('TIDAK', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          style: TextButton.styleFrom(foregroundColor: const Color(0xFF2E7D32)),
          child: const Text('YA, KELUAR', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );

  if (leave != true) return;
  if (kioskIsEnabled) {
    final context = appNavigatorKey.currentContext;
    if (context != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Kiosk Mode sedang aktif. Hubungi pengawas untuk keluar.'),
        ),
      );
    }
    return;
  }
  await SystemNavigator.pop();
}

Future<void> _goBack() async {
  // Gerbang versi berada di atas seluruh halaman Navigator. Ketika versi
  // ditolak, jangan membuka dialog di belakang lapisan tersebut.
  if (appVersionGateBlocked.value) {
    await SystemNavigator.pop();
    return;
  }
  final navigator = appNavigatorKey.currentState;
  if (navigator != null && navigator.canPop()) {
    await navigator.maybePop();
    return;
  }
  await _requestApplicationExit();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  // Sembunyikan status bar Android (jam, sinyal, dan notifikasi) di dalam app.
  // Pengguna tetap dapat memunculkannya sementara dengan mengusap dari tepi atas.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  await initializeDateFormatting('id_ID');

  var firebaseReady = false;
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    firebaseReady = true;
  } catch (error) {
    debugPrint('Firebase belum terkonfigurasi: $error');
  }

  runApp(VersatileCbtApp(onlineReady: firebaseReady));
}

class VersatileCbtApp extends StatelessWidget {
  const VersatileCbtApp({super.key, required this.onlineReady});
  final bool onlineReady;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: AppBranding.appName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Roboto',
        scaffoldBackgroundColor: warnaLatar,
        colorScheme: ColorScheme.fromSeed(seedColor: warnaUtama, primary: warnaUtama, surface: Colors.white),
        appBarTheme: const AppBarTheme(backgroundColor: Colors.white, foregroundColor: Color(0xFF202124), elevation: 0, centerTitle: false),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: Color(0xFFD9E0EA))),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: Color(0xFFD9E0EA))),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: warnaUtama, width: 1.5)),
        ),
      ),
      builder: (context, child) => Column(
        children: [
          Expanded(
            child: onlineReady
                ? AppVersionGate(child: child ?? const SizedBox.shrink())
                : child ?? const SizedBox.shrink(),
          ),
          const BlueStatusBar(
            showExit: true,
            onExit: _requestApplicationExit,
            onBack: _goBack,
          ),
        ],
      ),
      home: onlineReady
          ? const StudentLoginPage()
          : const SetupRequiredPage(),
    );
  }
}

class SetupRequiredPage extends StatelessWidget {
  const SetupRequiredPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.asset(AppBranding.logoAsset, width: 180),
            const SizedBox(height: 24),
            Text('${AppBranding.appName} belum terhubung ke Firebase', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 19)),
            const SizedBox(height: 10),
            const Text('Jalankan flutterfire configure dari folder student_app, lalu build ulang aplikasi.', textAlign: TextAlign.center, style: TextStyle(color: Colors.black54, height: 1.5)),
          ]),
        ),
      ),
    );
  }
}
