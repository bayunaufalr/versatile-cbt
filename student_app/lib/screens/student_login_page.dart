import 'package:flutter/material.dart';

import '../app_branding.dart';
import '../services/backend_service.dart';
import 'admin_dashboard_page.dart';
import 'dashboard_page.dart';

class StudentLoginPage extends StatefulWidget {
  const StudentLoginPage({super.key, this.initialSchoolCode = ''});

  final String initialSchoolCode;

  @override
  State<StudentLoginPage> createState() => _StudentLoginPageState();
}

class _StudentLoginPageState extends State<StudentLoginPage> {
  late final TextEditingController _schoolCodeController;
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _busy = false;
  bool _hidePassword = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _schoolCodeController = TextEditingController(text: widget.initialSchoolCode);
  }

  @override
  void dispose() {
    _schoolCodeController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final schoolCode = _schoolCodeController.text.trim().toUpperCase();
    if (schoolCode.isEmpty) {
      setState(() => _error = 'Kode sekolah wajib diisi.');
      return;
    }
    if (_emailController.text.trim().isEmpty || _passwordController.text.isEmpty) {
      setState(() => _error = 'Alamat e-mail dan password wajib diisi.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final profile = await BackendService.signInAccount(
        schoolCode: schoolCode,
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
      if (!mounted) return;

      final role = profile['role']?.toString() ?? 'student';
      final nextPage = role == 'student'
          ? DashboardPage(profile: profile)
          : AdminDashboardPage(profile: profile);

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => nextPage),
        (_) => false,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 390),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(25, 28, 25, 22),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x26000000),
                        blurRadius: 20,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Image.asset(
                            AppBranding.logoAsset,
                            width: 42,
                            height: 42,
                            fit: BoxFit.contain,
                          ),
                          const SizedBox(width: 11),
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppBranding.appName,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: Color(0xFF2B3542),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                AppBranding.tagline,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF7B8794),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 26),
                      const Text(
                        'Masuk',
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF202936),
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Gunakan kode sekolah dan akun yang telah diberikan administrator.',
                        style: TextStyle(fontSize: 11, color: Color(0xFF7B8794)),
                      ),
                      const SizedBox(height: 20),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(13, 13, 13, 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F6FC),
                          borderRadius: BorderRadius.circular(7),
                          border: const Border(
                            left: BorderSide(color: Color(0xFF2878C8), width: 2),
                          ),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.info, color: Color(0xFF2878C8), size: 13),
                                SizedBox(width: 7),
                                Text(
                                  'INFORMASI LOGIN',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF425268),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 9),
                            Text(
                              'Siswa masuk ke ruang ujian. Guru dan administrator masuk ke dashboard sesuai hak akses sekolahnya.',
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1.55,
                                color: Color(0xFF526173),
                              ),
                            ),
                            SizedBox(height: 7),
                            Text(
                              'Pastikan perangkat terhubung ke internet selama ujian berlangsung.',
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1.55,
                                color: Color(0xFF526173),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Kode Sekolah',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF344054),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _schoolCodeController,
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.next,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          hintText: 'Masukkan kode sekolah',
                          prefixIcon: Icon(Icons.apartment_outlined, size: 17),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Alamat E-mail',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF344054),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          hintText: 'nama@sekolah.sch.id',
                          prefixIcon: Icon(Icons.mail, size: 17),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Password',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF344054),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _passwordController,
                        obscureText: _hidePassword,
                        onSubmitted: (_) => _login(),
                        decoration: InputDecoration(
                          hintText: 'Password',
                          prefixIcon: const Icon(Icons.lock, size: 17),
                          suffixIcon: IconButton(
                            onPressed: () => setState(() => _hidePassword = !_hidePassword),
                            icon: Icon(
                              _hidePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                              size: 17,
                            ),
                          ),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _error!,
                          style: const TextStyle(color: Colors.red, fontSize: 11, height: 1.4),
                        ),
                      ],
                      const SizedBox(height: 17),
                      SizedBox(
                        width: double.infinity,
                        height: 42,
                        child: FilledButton(
                          onPressed: _busy ? null : _login,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF2372D2),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                          ),
                          child: _busy
                              ? const SizedBox(
                                  width: 19,
                                  height: 19,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Text(
                                  'Masuk',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Center(
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          children: [
                            const Text(
                              'Belum punya akun? ',
                              style: TextStyle(fontSize: 11, color: Color(0xFF7B8794)),
                            ),
                            GestureDetector(
                              onTap: () => setState(() => _error = 'Hubungi administrator sekolah untuk mendapatkan akun dan kode sekolah.'),
                              child: const Text(
                                'Hubungi administrator',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF2878C8),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Divider(color: Color(0xFFE8ECF1)),
                      const Text(
                        '© 2026 Versatile CBT',
                        style: TextStyle(fontSize: 9, color: Color(0xFF8A96A3)),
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
