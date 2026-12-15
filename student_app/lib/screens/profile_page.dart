import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../services/backend_service.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.profile});
  final Map<String, dynamic> profile;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  late bool _kioskEnabled;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _kioskEnabled = widget.profile['kiosk_enabled'] == true;
  }

  Future<void> _changeKiosk(bool enabled) async {
    setState(() {
      _saving = true;
      _kioskEnabled = enabled;
    });
    try {
      await BackendService.setKioskPreference(enabled);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(enabled ? 'Preferensi Kiosk Mode diaktifkan.' : 'Preferensi Kiosk Mode dinonaktifkan.')),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _kioskEnabled = !enabled);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Tidak dapat menyimpan pengaturan: $error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final schoolLogoUrl = profile['school_logo_url']?.toString().trim() ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Profil Peserta')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const SizedBox(height: 12),
          Center(child: Image.asset('assets/avatar_default.png', width: 104, height: 104)),
          if (schoolLogoUrl.isNotEmpty) ...[
            const SizedBox(height: 12),
            Center(
              child: Image.network(
                schoolLogoUrl,
                width: 120,
                height: 72,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Center(child: Text(profile['full_name'] as String? ?? 'Peserta', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
          Center(child: Text('ID Peserta: ${profile['student_number'] ?? profile['username'] ?? '-'}', style: const TextStyle(color: Colors.black54, fontSize: 12))),
          const SizedBox(height: 24),
          _infoRow('Sekolah', profile['school_name']?.toString() ?? 'Sekolah'),
          _infoRow('Tagline', profile['school_tagline']?.toString() ?? 'Sistem Ujian Digital'),
          _infoRow('Kode Sekolah', profile['school_code']?.toString() ?? '-'),
          _infoRow('Kelas', profile['class_name']?.toString() ?? '-'),
          _infoRow('Username', profile['username']?.toString() ?? '-'),
          const SizedBox(height: 24),
          Card(
            elevation: 0,
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13), side: const BorderSide(color: Color(0xFFE0E6EF))),
            child: SwitchListTile.adaptive(
              value: _kioskEnabled,
              onChanged: _saving ? null : _changeKiosk,
              activeThumbColor: warnaUtama,
              title: const Text('Kiosk Mode', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Izinkan aplikasi meminta mode layar terkunci ketika ujian mewajibkannya. Perangkat sekolah mungkin perlu disiapkan admin perangkat.', style: TextStyle(fontSize: 11, height: 1.4)),
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Catatan: tombol ini menyimpan preferensi peserta. Mode Lock Task penuh hanya tersedia bila perangkat telah dikelola dan aplikasi diizinkan oleh Device Policy Controller. Pada perangkat biasa, Android dapat hanya menawarkan Screen Pinning.',
            style: TextStyle(color: Colors.black54, fontSize: 11, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [Expanded(child: Text(label, style: const TextStyle(color: Colors.black54))), Text(value, style: const TextStyle(fontWeight: FontWeight.w600))]),
      );
}
