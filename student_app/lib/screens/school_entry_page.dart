import 'package:flutter/material.dart';

import '../app_branding.dart';
import 'student_login_page.dart';

class SchoolEntryPage extends StatefulWidget {
  const SchoolEntryPage({super.key});

  @override
  State<SchoolEntryPage> createState() => _SchoolEntryPageState();
}

class _SchoolEntryPageState extends State<SchoolEntryPage> {
  final TextEditingController _schoolController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _schoolController.dispose();
    super.dispose();
  }

  void _continue() {
    if (_schoolController.text.trim().isEmpty) {
      setState(() => _error = 'Kode sekolah wajib diisi.');
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudentLoginPage(initialSchoolCode: _schoolController.text.trim()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF238CCB), Color(0xFF1E45C8)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Container(
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(
                        AppBranding.logoAsset,
                        width: 175,
                        height: 66,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Masuk ke Versatile CBT',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF263449),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Masukkan ID sekolah untuk melanjutkan.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black54, fontSize: 12),
                      ),
                      const SizedBox(height: 26),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Kode Sekolah',
                          style: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _schoolController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          hintText: 'Masukkan ID Sekolah',
                          prefixIcon:
                              const Icon(Icons.account_balance_outlined),
                          errorText: _error,
                        ),
                        onChanged: (_) {
                          if (_error != null) {
                            setState(() => _error = null);
                          }
                        },
                        onSubmitted: (_) => _continue(),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton(
                          onPressed: _continue,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF2372D2),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          child: const Text(
                            'Masuk',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Versatile CBT',
                        style: TextStyle(fontSize: 11, color: Colors.black45),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Masukkan kode sekolah',
                        style: TextStyle(fontSize: 11, color: Colors.black45),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
