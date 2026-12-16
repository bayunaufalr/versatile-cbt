import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_branding.dart';
import '../app_theme.dart';
import '../services/backend_service.dart';
import '../services/kiosk_service.dart';
import '../widgets/change_password_dialog.dart';
import 'exam_detail_sheet.dart';
import 'exam_page.dart';
import 'profile_page.dart';
import 'student_communication_page.dart';
import 'submitted_page.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.profile});

  final Map<String, dynamic> profile;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _examListKey = GlobalKey();
  final GlobalKey _historyKey = GlobalKey();

  bool _loading = true;
  String? _error;
  late Map<String, dynamic> _profile;
  List<Map<String, dynamic>> _exams = [];
  List<Map<String, dynamic>> _attempts = [];
  String _statusFilter = 'Semua status';
  String _subjectFilter = 'Semua mapel';
  bool _accessConsentPrompted = false;

  @override
  void initState() {
    super.initState();
    _profile = Map<String, dynamic>.from(widget.profile);
    unawaited(_loadDashboard());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadDashboard() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait([
        BackendService.loadMyProfile(),
        BackendService.loadExams(),
        BackendService.loadMyAttempts(),
      ]);
      if (!mounted) return;
      setState(() {
        _profile = results[0] as Map<String, dynamic>;
        _exams = results[1] as List<Map<String, dynamic>>;
        _attempts = results[2] as List<Map<String, dynamic>>;
        _loading = false;
      });
      if (_profile['role'] == 'student') {
        unawaited(_ensureAccessLoggingConsent());
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  bool _hasSubmittedAttempt(String examId) {
    return _attempts.any(
      (attempt) =>
          attempt['exam_id'] == examId && attempt['status'] != 'in_progress',
    );
  }

  bool _hasActiveAttempt(String examId) {
    return _attempts.any(
      (attempt) =>
          attempt['exam_id'] == examId && attempt['status'] == 'in_progress',
    );
  }

  Future<void> _openLatestResult(Map<String, dynamic> exam) async {
    try {
      final completed = _attempts
          .where(
            (attempt) =>
                attempt['exam_id'] == exam['id'] &&
                attempt['status'] != 'in_progress',
          )
          .toList();
      if (completed.isEmpty) return;
      completed.sort(
        (a, b) =>
            (b['attempt_number'] as int).compareTo(a['attempt_number'] as int),
      );
      final attemptId = completed.first['id'] as String;
      final result = await BackendService.getMyExamResult(attemptId);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SubmittedPage(
            profile: _profile,
            exam: exam,
            result: result,
            attemptId: attemptId,
          ),
        ),
      );
    } catch (error) {
      _showMessage('Tidak dapat membuka hasil ujian: $error');
    }
  }

  Future<void> _openExamDetail(Map<String, dynamic> exam) async {
    final examId = exam['id'] as String;
    final alreadyAttempted = _hasSubmittedAttempt(examId);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.82,
          minChildSize: 0.55,
          maxChildSize: 0.95,
          builder: (context, scrollController) {
            return ExamDetailSheet(
              exam: exam,
              scrollController: scrollController,
              kioskEnabled: _profile['kiosk_enabled'] == true,
              alreadyAttempted: alreadyAttempted,
              onStart: (password) async {
                Navigator.of(sheetContext).pop();
                await _startExam(exam, password);
              },
            );
          },
        );
      },
    );
  }

  Future<void> _startExam(Map<String, dynamic> exam, String? password) async {
    final requiresKiosk = exam['require_kiosk'] == true;
    if (requiresKiosk) {
      if (_profile['kiosk_enabled'] != true) {
        _showMessage(
          'Aktifkan Kiosk Mode pada halaman Profil terlebih dahulu.',
        );
        return;
      }
      final entered = await KioskService.requestStart();
      if (!entered) {
        _showMessage(
          'Perangkat belum masuk Kiosk Mode. Periksa pengaturan perangkat atau minta bantuan administrator.',
        );
        return;
      }
    }

    try {
      if (_profile['role'] == 'student' &&
          _profile['access_logging_consent'] == true) {
        await BackendService.recordAccessLogIfAllowed(profile: _profile);
      }
      final examId = exam['id'] as String;
      final attemptId = await BackendService.startExam(
        examId: examId,
        password: password,
      );
      final loaded = await Future.wait([
        BackendService.loadAttempt(attemptId),
        BackendService.loadQuestions(examId, attemptId: attemptId),
      ]);
      if (!mounted) return;
      final attempt = loaded[0] as Map<String, dynamic>;
      final questions = loaded[1] as List<Map<String, dynamic>>;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ExamPage(
            exam: exam,
            profile: _profile,
            attemptId: attemptId,
            deadlineAt: DateTime.parse(
              attempt['deadline_at'] as String,
            ).toLocal(),
            startedAt: DateTime.parse(
              attempt['started_at'] as String,
            ).toLocal(),
            questions: questions,
            initialAnswers: Map<String, dynamic>.from(
              (attempt['answers'] as Map? ?? {}).map(
                (key, value) => MapEntry(key.toString(), value),
              ),
            ),
          ),
        ),
      );
      if (mounted) await _loadDashboard();
    } catch (error) {
      if (requiresKiosk) await KioskService.stop();
      if (mounted) {
        _showMessage(error.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openChangePassword() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => const ChangePasswordDialog(),
    );
    if (!mounted) return;
    if (changed == true) {
      _showMessage('Password berhasil diperbarui.');
    }
  }

  Future<void> _openProfile() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => ProfilePage(profile: _profile)));
    if (mounted) await _loadDashboard();
  }

  Future<void> _logout() async {
    await BackendService.signOut();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
  }

  Future<void> _confirmLogout() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Keluar dari akun?'),
        content: const Text(
          'Anda akan kembali ke halaman masuk Versatile CBT.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('BATAL'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('KELUAR'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) await _logout();
  }

  String _greetingForHour(int hour) {
    if (hour >= 4 && hour < 11) return 'Selamat pagi';
    if (hour >= 11 && hour < 15) return 'Selamat siang';
    if (hour >= 15 && hour < 19) return 'Selamat sore';
    return 'Selamat malam';
  }

  String _examStatus(Map<String, dynamic> exam) {
    final now = DateTime.now();
    final start = DateTime.parse(exam['starts_at'] as String).toLocal();
    final end = DateTime.parse(exam['ends_at'] as String).toLocal();
    if (now.isBefore(start)) return 'Dijadwalkan';
    if (now.isAfter(end)) return 'Berakhir';
    return 'Tersedia';
  }

  Future<void> _showExamFilter(List<Map<String, dynamic>> exams) async {
    final subjects =
        <String>{
          'Semua mapel',
          ...exams.map((exam) => exam['subject']?.toString() ?? 'Umum'),
        }.toList()..sort((a, b) {
          if (a == 'Semua mapel') return -1;
          if (b == 'Semua mapel') return 1;
          return a.compareTo(b);
        });
    var selectedStatus = _statusFilter;
    var selectedSubject = _subjectFilter;
    final pageContext = context;
    final result = await showDialog<Map<String, String>>(
      context: pageContext,
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          title: const Text('Filter tes/ujian'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedStatus,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Status ujian'),
                items: const [
                  DropdownMenuItem(
                    value: 'Semua status',
                    child: Text('Semua status'),
                  ),
                  DropdownMenuItem(value: 'Tersedia', child: Text('Tersedia')),
                  DropdownMenuItem(
                    value: 'Dijadwalkan',
                    child: Text('Dijadwalkan'),
                  ),
                  DropdownMenuItem(value: 'Berakhir', child: Text('Berakhir')),
                ],
                onChanged: (value) {
                  setDialogState(
                    () => selectedStatus = value ?? 'Semua status',
                  );
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: subjects.contains(selectedSubject)
                    ? selectedSubject
                    : 'Semua mapel',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Mata pelajaran'),
                items: subjects
                    .map(
                      (subject) => DropdownMenuItem(
                        value: subject,
                        child: Text(subject, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  setDialogState(
                    () => selectedSubject = value ?? 'Semua mapel',
                  );
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, {
                'status': 'Semua status',
                'subject': 'Semua mapel',
              }),
              child: const Text('RESET'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, {
                'status': selectedStatus,
                'subject': selectedSubject,
              }),
              child: const Text('TERAPKAN'),
            ),
          ],
        ),
      ),
    );
    if (!pageContext.mounted || result == null) return;
    setState(() {
      _statusFilter = result['status'] ?? 'Semua status';
      _subjectFilter = result['subject'] ?? 'Semua mapel';
    });
  }

  Future<void> _closeDrawerIfOpen() async {
    final scaffold = _scaffoldKey.currentState;
    if (scaffold?.isDrawerOpen != true) return;

    // Tutup drawer melalui Scaffold, bukan Navigator.maybePop().
    // maybePop() akan memicu PopScope dashboard yang memang mencegah pop
    // dan menampilkan dialog keluar aplikasi.
    scaffold!.closeDrawer();
    await Future<void>.delayed(const Duration(milliseconds: 260));
  }

  Future<void> _scrollTo(GlobalKey key) async {
    await _closeDrawerIfOpen();
    if (!mounted) return;
    final targetContext = key.currentContext;
    if (targetContext == null || !targetContext.mounted) return;
    await Scrollable.ensureVisible(
      targetContext,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
      alignment: 0.04,
    );
  }

  Future<void> _scrollToTop() async {
    await _closeDrawerIfOpen();
    if (!mounted || !_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
  }

  Future<void> _openCommunications(int tabIndex) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudentCommunicationPage(
          profile: _profile,
          initialTabIndex: tabIndex,
        ),
      ),
    );
  }

  void _showNoNotifications() {
    unawaited(_openCommunications(1));
  }

  void _showDiscussionNotice() {
    unawaited(_openCommunications(2));
  }

  void _showTaskNotice() {
    unawaited(_openCommunications(0));
  }

  Future<void> _ensureAccessLoggingConsent() async {
    if (_accessConsentPrompted || !mounted) return;
    _accessConsentPrompted = true;
    final consent = _profile['access_logging_consent'];
    if (consent == true) {
      await BackendService.recordAccessLogIfAllowed(profile: _profile);
      return;
    }
    if (consent == false) return;

    final allowed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Informasi keamanan akses'),
        content: const Text(
          'Untuk keamanan ujian, Versatile CBT dapat mencatat IP publik, perkiraan wilayah jaringan, penyedia internet, model perangkat, dan sistem operasi. Perkiraan lokasi berasal dari IP, bukan GPS, sehingga dapat meleset. IP dikirim ke layanan ipwho.is untuk estimasi jaringan. Data dapat dilihat Administrator dan petugas sekolah sesuai hak akses. Anda dapat menolak pencatatan ini.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('TOLAK'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SETUJU'),
          ),
        ],
      ),
    );
    if (!mounted || allowed == null) return;
    try {
      await BackendService.setAccessLoggingConsent(allowed);
      _profile['access_logging_consent'] = allowed;
      if (allowed) {
        await BackendService.recordAccessLogIfAllowed(profile: _profile);
      }
    } catch (error) {
      if (!mounted) return;
      _showMessage('Pengaturan pencatatan akses gagal disimpan: $error');
    }
  }

  Widget _buildDrawer() {
    final studentName = _profile['full_name']?.toString() ?? 'Peserta';
    final className = _profile['class_name']?.toString() ?? 'Peserta didik';
    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
              color: warnaUtama,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Image.asset(
                    AppBranding.logoAsset,
                    width: 54,
                    height: 54,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    AppBranding.appName,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    studentName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    className,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.dashboard_outlined),
              title: const Text('Dashboard'),
              selected: true,
              onTap: _scrollToTop,
            ),
            ListTile(
              leading: const Icon(Icons.assignment_outlined),
              title: const Text('Daftar Tes/Ujian'),
              onTap: () => _scrollTo(_examListKey),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Riwayat Ujian'),
              onTap: () => _scrollTo(_historyKey),
            ),
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: const Text('Profil'),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_openProfile());
              },
            ),
            ListTile(
              leading: const Icon(Icons.lock_reset_outlined),
              title: const Text('Perbarui Akun'),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_openChangePassword());
              },
            ),
            const Spacer(),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout, color: Colors.redAccent),
              title: const Text(
                'Keluar',
                style: TextStyle(color: Colors.redAccent),
              ),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_confirmLogout());
              },
            ),
          ],
        ),
      ),
    );
  }

  AppBar _buildTopBar() {
    return AppBar(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      toolbarHeight: 64,
      leading: IconButton(
        tooltip: 'Buka menu',
        onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        icon: const Icon(Icons.menu, size: 28),
      ),
      titleSpacing: 2,
      title: const Text(
        AppBranding.appName,
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      actions: [
        IconButton(
          tooltip: 'Notifikasi',
          onPressed: _showNoNotifications,
          icon: const Icon(Icons.notifications_none_rounded, size: 26),
        ),
        IconButton(
          tooltip: 'Ruang diskusi',
          onPressed: _showDiscussionNotice,
          icon: const Icon(Icons.forum_outlined, size: 25),
        ),
        PopupMenuButton<String>(
          tooltip: 'Menu akun',
          onSelected: (value) {
            if (value == 'profile') {
              unawaited(_openProfile());
            } else if (value == 'password') {
              unawaited(_openChangePassword());
            } else if (value == 'logout') {
              unawaited(_confirmLogout());
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'profile', child: Text('Profil')),
            PopupMenuItem(value: 'password', child: Text('Perbarui Akun')),
            PopupMenuDivider(),
            PopupMenuItem(value: 'logout', child: Text('Keluar')),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Image.asset(
              'assets/avatar_default.png',
              width: 42,
              height: 42,
              fit: BoxFit.contain,
            ),
          ),
        ),
        const SizedBox(width: 6),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, thickness: 1, color: Color(0xFFE8EBF0)),
      ),
    );
  }

  Widget _buildWelcome(DateTime jakartaNow) {
    final studentName = _profile['full_name']?.toString() ?? 'Peserta';
    final className = _profile['class_name']?.toString() ?? 'Peserta Didik';
    final dateLabel = DateFormat(
      'EEEE, dd MMM yyyy',
      'id_ID',
    ).format(jakartaNow);
    final greeting = _greetingForHour(jakartaNow.hour);

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$greeting, $studentName',
            style: const TextStyle(
              fontSize: 25,
              height: 1.18,
              fontWeight: FontWeight.w800,
              color: Color(0xFF263342),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Peserta Didik • $dateLabel',
            style: const TextStyle(fontSize: 14, color: Color(0xFF647180)),
          ),
          const SizedBox(height: 4),
          Text(
            'Kelas $className • Zona waktu Asia/Jakarta',
            style: TextStyle(fontSize: 12, color: Color(0xFF8A95A3)),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 9,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _openProfile,
                icon: const Icon(Icons.person_outline, size: 18),
                label: const Text('Profil'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF263342),
                  side: const BorderSide(color: Color(0xFFD7DFE9)),
                  backgroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _openChangePassword,
                icon: const Icon(Icons.key_outlined, size: 18),
                label: const Text('Perbarui Akun'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF263342),
                  side: const BorderSide(color: Color(0xFFD7DFE9)),
                  backgroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPanel({
    required IconData icon,
    required String title,
    required Widget child,
    String? actionLabel,
    VoidCallback? onAction,
    Widget? badge,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(18, 10, 18, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: const Color(0xFFE4E9F0)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x080F2544),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(17, 16, 15, 14),
            child: Row(
              children: [
                Icon(icon, color: warnaUtama, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF303C4A),
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (badge != null) ...[const SizedBox(width: 7), badge],
                    ],
                  ),
                ),
                if (actionLabel != null)
                  TextButton(
                    onPressed: onAction,
                    style: TextButton.styleFrom(
                      foregroundColor: warnaUtama,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(actionLabel),
                        const SizedBox(width: 2),
                        const Icon(Icons.chevron_right, size: 19),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE9EDF2)),
          child,
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String message,
    String? detail,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 25),
      child: Column(
        children: [
          Icon(icon, size: 43, color: const Color(0xFFB7C0CC)),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF7B8794),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: 5),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF98A2AE), fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTaskPanel() {
    return _buildPanel(
      icon: Icons.checklist_rounded,
      title: 'Tugas Perlu Dikerjakan',
      actionLabel: 'Lihat semua',
      onAction: _showTaskNotice,
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: BackendService.watchStudentAssignments(
          schoolCode: _profile['school_code']?.toString() ?? '',
          className: _profile['class_name']?.toString() ?? '',
        ),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _buildEmptyState(
              icon: Icons.cloud_off_outlined,
              message: 'Penugasan tidak dapat dimuat.',
              detail: snapshot.error.toString(),
            );
          }
          if (!snapshot.hasData) {
            return const Padding(
              padding: EdgeInsets.all(22),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final docs = snapshot.data!.docs.take(3).toList();
          if (docs.isEmpty) {
            return _buildEmptyState(
              icon: Icons.task_alt_rounded,
              message: 'Belum ada tugas tambahan dari guru.',
            );
          }
          return Column(
            children: [
              for (var index = 0; index < docs.length; index++) ...[
                ListTile(
                  leading: const Icon(
                    Icons.assignment_outlined,
                    color: warnaUtama,
                  ),
                  title: Text(
                    docs[index].data()['title']?.toString() ?? 'Penugasan',
                  ),
                  subtitle: Text(
                    '${docs[index].data()['subject'] ?? 'Umum'} • ${docs[index].data()['createdByName'] ?? 'Guru'}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _showTaskNotice(),
                ),
                if (index != docs.length - 1)
                  const Divider(height: 1, indent: 16, endIndent: 16),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildPendingExamPanel(List<Map<String, dynamic>> pendingExams) {
    final preview = pendingExams.take(3).toList();
    return _buildPanel(
      icon: Icons.assignment_turned_in_outlined,
      title: 'Tes Perlu Dikerjakan',
      badge: CircleAvatar(
        radius: 12,
        backgroundColor: warnaUtama,
        child: Text(
          '${pendingExams.length}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      actionLabel: 'Lihat semua',
      onAction: () => _scrollTo(_examListKey),
      child: preview.isEmpty
          ? _buildEmptyState(
              icon: Icons.check_circle_outline,
              message: 'Tidak ada tes yang perlu dikerjakan.',
              detail: 'Periksa kembali nanti untuk melihat ujian terbaru.',
            )
          : Column(
              children: [
                for (var index = 0; index < preview.length; index++) ...[
                  _PendingExamTile(
                    exam: preview[index],
                    status: _examStatus(preview[index]),
                    hasActive: _hasActiveAttempt(
                      preview[index]['id'] as String,
                    ),
                    onTap: () => _openExamDetail(preview[index]),
                  ),
                  if (index != preview.length - 1)
                    const Divider(height: 1, indent: 16, endIndent: 16),
                ],
              ],
            ),
    );
  }

  Widget _buildAnnouncementPanel() {
    return _buildPanel(
      icon: Icons.campaign_outlined,
      title: 'Pengumuman & Notifikasi',
      actionLabel: 'Lihat semua',
      onAction: _showNoNotifications,
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: BackendService.watchStudentNotifications(
          schoolCode: _profile['school_code']?.toString() ?? '',
          className: _profile['class_name']?.toString() ?? '',
        ),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _buildEmptyState(
              icon: Icons.cloud_off_outlined,
              message: 'Notifikasi tidak dapat dimuat.',
              detail: snapshot.error.toString(),
            );
          }
          if (!snapshot.hasData) {
            return const Padding(
              padding: EdgeInsets.all(22),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final docs = snapshot.data!.docs.take(3).toList();
          if (docs.isEmpty) {
            return _buildEmptyState(
              icon: Icons.notifications_none_rounded,
              message: 'Belum ada pengumuman.',
              detail:
                  'Informasi dari administrator atau guru akan tampil di sini.',
            );
          }
          return Column(
            children: [
              for (var index = 0; index < docs.length; index++) ...[
                ListTile(
                  leading: const Icon(
                    Icons.notifications_active_outlined,
                    color: warnaUtama,
                  ),
                  title: Text(
                    docs[index].data()['title']?.toString() ?? 'Informasi',
                  ),
                  subtitle: Text(
                    '${docs[index].data()['message'] ?? ''}\n${docs[index].data()['createdByName'] ?? 'Guru/Admin'}',
                  ),
                  isThreeLine: true,
                  onTap: _showNoNotifications,
                ),
                if (index != docs.length - 1)
                  const Divider(height: 1, indent: 16, endIndent: 16),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildDiscussionPanel() {
    return _buildPanel(
      icon: Icons.forum_outlined,
      title: 'Ruang Diskusi',
      actionLabel: 'Lihat semua',
      onAction: _showDiscussionNotice,
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: BackendService.watchStudentDiscussionRooms(
          schoolCode: _profile['school_code']?.toString() ?? '',
          className: _profile['class_name']?.toString() ?? '',
        ),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _buildEmptyState(
              icon: Icons.cloud_off_outlined,
              message: 'Ruang diskusi tidak dapat dimuat.',
              detail: snapshot.error.toString(),
            );
          }
          if (!snapshot.hasData) {
            return const Padding(
              padding: EdgeInsets.all(22),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final docs = snapshot.data!.docs.take(3).toList();
          if (docs.isEmpty) {
            return _buildEmptyState(
              icon: Icons.forum_outlined,
              message: 'Belum ada ruang diskusi.',
              detail: 'Guru dapat membuat ruang diskusi untuk kelas Anda.',
            );
          }
          return Column(
            children: [
              for (var index = 0; index < docs.length; index++) ...[
                ListTile(
                  leading: const Icon(Icons.forum_outlined, color: warnaUtama),
                  title: Text(
                    docs[index].data()['title']?.toString() ?? 'Diskusi',
                  ),
                  subtitle: Text(
                    '${docs[index].data()['subject'] ?? 'Umum'} • ${docs[index].data()['createdByName'] ?? 'Guru'}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showDiscussionNotice,
                ),
                if (index != docs.length - 1)
                  const Divider(height: 1, indent: 16, endIndent: 16),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildExamList(List<Map<String, dynamic>> classExams) {
    final filteredExams = classExams.where((exam) {
      final statusMatches =
          _statusFilter == 'Semua status' || _examStatus(exam) == _statusFilter;
      final subjectMatches =
          _subjectFilter == 'Semua mapel' ||
          (exam['subject']?.toString() ?? 'Umum') == _subjectFilter;
      return statusMatches && subjectMatches;
    }).toList();

    return Column(
      key: _examListKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(19, 22, 18, 10),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Daftar Tes/Ujian',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF303C4A),
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _showExamFilter(classExams),
                icon: const Icon(Icons.filter_list, size: 17),
                label: const Text('Filter'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF263342),
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFD7DFE9)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (filteredExams.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: _EmptyCard(
              message: classExams.isEmpty
                  ? 'Belum ada ujian yang tersedia untuk akun ini.'
                  : 'Tidak ada ujian yang sesuai dengan filter. Ubah filter untuk melihat ujian lainnya.',
            ),
          )
        else
          ...filteredExams.map(
            (exam) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: _ExamCard(
                exam: exam,
                status: _examStatus(exam),
                hasSubmitted: _hasSubmittedAttempt(exam['id'] as String),
                hasActive: _hasActiveAttempt(exam['id'] as String),
                onTap: () {
                  if (_hasSubmittedAttempt(exam['id'] as String) &&
                      exam['allow_retake'] != true) {
                    _openLatestResult(exam);
                  } else {
                    _openExamDetail(exam);
                  }
                },
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildHistory(List<Map<String, dynamic>> classExams) {
    final completedExams = classExams
        .where((exam) => _hasSubmittedAttempt(exam['id'] as String))
        .toList();
    return Column(
      key: _historyKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(19, 22, 18, 10),
          child: Row(
            children: [
              const Icon(Icons.history, color: warnaUtama, size: 22),
              const SizedBox(width: 9),
              const Expanded(
                child: Text(
                  'Riwayat Ujian',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF303C4A),
                  ),
                ),
              ),
              Text(
                '${completedExams.length} ujian',
                style: const TextStyle(color: Colors.black54, fontSize: 11),
              ),
            ],
          ),
        ),
        if (completedExams.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: _EmptyCard(
              message: 'Belum ada ujian yang selesai dikerjakan.',
            ),
          )
        else
          ...completedExams.map(
            (exam) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: _ExamCard(
                exam: {...exam, 'allow_retake': false},
                status: _examStatus(exam),
                hasSubmitted: true,
                hasActive: false,
                onTap: () => _openLatestResult(exam),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final jakartaNow = DateTime.now().toUtc().add(const Duration(hours: 7));
    final classExams = _exams.where((exam) {
      final targetClass = exam['class_name'] as String?;
      final studentClass = _profile['class_name']?.toString() ?? '';
      return BackendService.classCanTakeExam(targetClass, studentClass);
    }).toList();
    final pendingExams = classExams.where((exam) {
      final examId = exam['id'] as String;
      return !_hasSubmittedAttempt(examId) && _examStatus(exam) != 'Berakhir';
    }).toList();

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _confirmLogout();
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: warnaLatar,
        appBar: _buildTopBar(),
        drawer: _buildDrawer(),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.cloud_off_outlined,
                        size: 42,
                        color: Color(0xFF9AA5B1),
                      ),
                      const SizedBox(height: 12),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _loadDashboard,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Coba lagi'),
                      ),
                    ],
                  ),
                ),
              )
            : RefreshIndicator(
                onRefresh: _loadDashboard,
                color: warnaUtama,
                child: ListView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    _buildWelcome(jakartaNow),
                    _buildTaskPanel(),
                    _buildPendingExamPanel(pendingExams),
                    _buildAnnouncementPanel(),
                    _buildDiscussionPanel(),
                    _buildExamList(classExams),
                    _buildHistory(classExams),
                    const SizedBox(height: 25),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Column(
                        children: [
                          Text(
                            '© ${jakartaNow.year} ${AppBranding.appName}',
                            style: const TextStyle(
                              color: Color(0xFF98A2AE),
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 5),
                          const Text(
                            'Platform Ujian Digital',
                            style: TextStyle(
                              color: Color(0xFF98A2AE),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _PendingExamTile extends StatelessWidget {
  const _PendingExamTile({
    required this.exam,
    required this.status,
    required this.hasActive,
    required this.onTap,
  });

  final Map<String, dynamic> exam;
  final String status;
  final bool hasActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final statusText = status == 'Tersedia' ? 'Tersedia sekarang' : 'Terjadwal';
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(17, 14, 17, 14),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: warnaUtama.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(Icons.assignment_outlined, color: warnaUtama),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    exam['title']?.toString() ?? 'Ujian',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF293442),
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    exam['subject']?.toString() ?? 'Umum',
                    style: const TextStyle(
                      color: Color(0xFF7B8794),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  statusText,
                  style: TextStyle(
                    color: status == 'Tersedia'
                        ? const Color(0xFF2E8556)
                        : const Color(0xFF8A6B2D),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  hasActive ? 'Lanjutkan ›' : 'Lihat detail ›',
                  style: const TextStyle(
                    color: warnaUtama,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ExamCard extends StatelessWidget {
  const _ExamCard({
    required this.exam,
    required this.status,
    required this.hasSubmitted,
    required this.hasActive,
    required this.onTap,
  });

  final Map<String, dynamic> exam;
  final String status;
  final bool hasSubmitted;
  final bool hasActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final allowRetake = exam['allow_retake'] == true;
    final done = hasSubmitted && !allowRetake;
    final ended = status == 'Berakhir';
    final scoreHidden = done && exam['show_score'] != true;
    final statusColor = status == 'Tersedia'
        ? const Color(0xFF269A57)
        : ended
        ? const Color(0xFFB64050)
        : const Color(0xFF8B97A8);
    final statusLabel = status == 'Tersedia'
        ? 'Terbit'
        : ended
        ? 'Tutup'
        : 'Terjadwal';

    return Card(
      elevation: 0,
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: statusColor, width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    exam['title'] as String? ?? 'Ujian',
                    style: const TextStyle(
                      color: Color(0xFF252E39),
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    done ? 'Selesai' : statusLabel,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              '${exam['subject'] ?? 'Umum'} • ${exam['class_name'] ?? 'Semua kelas'}',
              style: const TextStyle(color: Colors.black54, fontSize: 12),
            ),
            Text(
              'Pembuat soal: ${exam['created_by_name'] ?? 'Guru/Admin'}',
              style: const TextStyle(color: Colors.black54, fontSize: 11),
            ),
            if (done)
              Padding(
                padding: const EdgeInsets.only(top: 13),
                child: SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton(
                    onPressed: scoreHidden ? null : onTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: scoreHidden
                          ? const Color(0xFF9DA3AD)
                          : const Color(0xFF247A36),
                      disabledBackgroundColor: const Color(0xFF9DA3AD),
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    child: Text(
                      scoreHidden ? 'Nilai tidak dapat dilihat' : 'Lihat Nilai',
                    ),
                  ),
                ),
              )
            else if (!ended)
              Padding(
                padding: const EdgeInsets.only(top: 13),
                child: SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton(
                    onPressed: onTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF247A36),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    child: Text(hasActive ? 'Lanjutkan Ujian' : 'Lihat Detail'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5EAF1)),
      ),
      child: Text(
        message,
        style: const TextStyle(color: Colors.black54, fontSize: 12),
      ),
    );
  }
}
