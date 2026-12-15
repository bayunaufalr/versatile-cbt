import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class BlueStatusBar extends StatefulWidget {
  const BlueStatusBar({
    super.key,
    this.onExit,
    this.onBack,
    this.showExit = false,
  });

  final VoidCallback? onExit;
  final VoidCallback? onBack;
  final bool showExit;

  @override
  State<BlueStatusBar> createState() => _BlueStatusBarState();
}

class _BlueStatusBarState extends State<BlueStatusBar> with WidgetsBindingObserver {
  final Battery _battery = Battery();
  final Connectivity _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  Timer? _clockTimer;
  Timer? _batteryTimer;
  DateTime _now = DateTime.now();
  int? _level;
  BatteryState? _state;
  bool _hasNetwork = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshBattery());
    unawaited(_refreshNetwork());
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen(_setNetwork);
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    _batteryTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_refreshBattery()),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshBattery());
      unawaited(_refreshNetwork());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _batteryTimer?.cancel();
    _connectivitySubscription?.cancel();
    super.dispose();
  }

  void _setNetwork(List<ConnectivityResult> results) {
    final connected = results.any((item) => item != ConnectivityResult.none);
    if (mounted && connected != _hasNetwork) {
      setState(() => _hasNetwork = connected);
    }
  }

  Future<void> _refreshNetwork() async {
    try {
      _setNetwork(await _connectivity.checkConnectivity());
    } catch (_) {
      if (mounted) setState(() => _hasNetwork = false);
    }
  }

  Future<void> _refreshBattery() async {
    try {
      final level = await _battery.batteryLevel;
      final state = await _battery.batteryState;
      if (mounted) {
        setState(() {
          _now = DateTime.now();
          _level = level;
          _state = state;
        });
      }
    } catch (_) {
      // Informasi baterai tidak tersedia pada sebagian perangkat.
    }
  }

  IconData get _batteryIcon {
    if (_state == BatteryState.charging || _state == BatteryState.full) {
      return Icons.battery_charging_full;
    }
    if ((_level ?? 50) >= 70) return Icons.battery_full;
    if ((_level ?? 50) >= 35) return Icons.battery_4_bar;
    return Icons.battery_2_bar;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF2878C8),
      child: SizedBox(
        height: 40,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          child: Row(
            children: [
              if (widget.showExit)
                _BarAction(
                  icon: Icons.close,
                  tooltip: 'Keluar aplikasi',
                  onTap: widget.onExit,
                ),
              Text(
                DateFormat('hh:mm:ss a', 'en_US').format(_now),
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Icon(_batteryIcon, color: const Color(0xFFDDF49C), size: 17),
              const SizedBox(width: 5),
              Text(_level == null ? '--%' : '$_level%', style: const TextStyle(color: Colors.white, fontSize: 12)),
              const SizedBox(width: 10),
              Icon(Icons.circle, color: _hasNetwork ? const Color(0xFF72D34A) : const Color(0xFFFFD166), size: 12),
              const SizedBox(width: 5),
              Text(_hasNetwork ? 'Online' : 'Offline', style: const TextStyle(color: Colors.white, fontSize: 12)),
              const SizedBox(width: 9),
              _BarAction(icon: Icons.arrow_back, tooltip: 'Kembali', onTap: widget.onBack),
              _BarAction(icon: Icons.refresh, tooltip: 'Perbarui status', onTap: () {
                unawaited(_refreshBattery());
                unawaited(_refreshNetwork());
              }),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarAction extends StatelessWidget {
  const _BarAction({required this.icon, required this.tooltip, this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 18, color: Colors.white70),
    );
  }
}
