import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_branding.dart';
import '../services/backend_service.dart';
import '../services/kiosk_service.dart';
import '../widgets/change_password_dialog.dart';
import 'exam_detail_sheet.dart';
import 'exam_page.dart';
import 'submitted_page.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.profile});
  final Map<String, dynamic> profile;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  bool _loading = true;
  String? _error;
  late Map<String, dynamic> _profile;
  List<Map<String, dynamic>> _exams = [];
  List<Map<String, dynamic>> _attempts = [];
  String _statusFilter = 'Semua status';
  String _subjectFilter = 'Semua mapel';

  @override
  void initState() {
    super.initState();
    _profile = Map<String, dynamic>.from(widget.profile);
    unawaited(_loadDashboard());
  }

  Future<void> _loadDashboard() async {
    setState(() {
      _loading = true;
      _error = null;
    });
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
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  bool _hasSubmittedAttempt(String examId) {
    return _attempts.any((attempt) => attempt['exam_id'] == examId && attempt['status'] != 'in_progress');
  }

  bool _hasActiveAttempt(String examId) {
    return _attempts.any((attempt) => attempt['exam_id'] == examId && attempt['status'] == 'in_progress');
  }

  Future<void> _openLatestResult(Map<String, dynamic> exam) async {
    try {
      final completed = _attempts.where((attempt) =>
          attempt['exam_id'] == exam['id'] && attempt['status'] != 'in_progress').toList();
      if (completed.isEmpty) return;
      completed.sort((a, b) => (b['attempt_number'] as int).compareTo(a['attempt_number'] as int));
      final result = await BackendService.getMyExamResult(completed.first['id'] as String);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SubmittedPage(
            profile: _profile,
            exam: exam,
            result: result,
            attemptId: completed.first['id'] as String,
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
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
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
        _showMessage('Aktifkan Kiosk Mode pada tab Profil terlebih dahulu.');
        return;
      }
      final entered = await KioskService.requestStart();
      if (!entered) {
        _showMessage('Perangkat belum masuk Kiosk Mode. Periksa pengaturan perangkat atau minta bantuan admin sekolah.');
        return;
      }
    }

    try {
      final examId = exam['id'] as String;
      // startExam akan mengembalikan percobaan aktif bila peserta sedang
      // melanjutkan ujian, sekaligus tetap memeriksa password jika diwajibkan.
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
            deadlineAt: DateTime.parse(attempt['deadline_at'] as String).toLocal(),
            startedAt: DateTime.parse(attempt['started_at'] as String).toLocal(),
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
      if (mounted) _showMessage(error.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openChangePassword() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => const ChangePasswordDialog(),
    );
    if (!mounted) return;
    if (changed == true) {
      _showMessage('Password berhasil diubah.');
    }
  }

  Future<void> _logout() async {
    await BackendService.signOut();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
  }

  String _greetingForHour(int hour) {
    if (hour >= 4 && hour < 11) return 'Selamat pagi';
    if (hour >= 11 && hour < 15) return 'Selamat siang';
    if (hour >= 15 && hour < 19) return 'Selamat sore';
    return 'Selamat malam';
  }

  Future<void> _confirmBackToLogin() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Kembali ke halaman masuk?'),
        content: const Text('Anda akan keluar dari akun yang sedang digunakan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('BATAL')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('KELUAR')),
        ],
      ),
    );
    if (leave == true && mounted) {
      await BackendService.signOut();
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
    }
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
    final subjects = <String>{
      'Semua mapel',
      ...exams.map((exam) => exam['subject']?.toString() ?? 'Umum'),
    }.toList()
      ..sort((a, b) {
        if (a == 'Semua mapel') return -1;
        if (b == 'Semua mapel') return 1;
        return a.compareTo(b);
      });
    var selectedStatus = _statusFilter;
    var selectedSubject = _subjectFilter;
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Filter tes/ujian'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedStatus,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Status ujian'),
                items: const [
                  DropdownMenuItem(value: 'Semua status', child: Text('Semua status')),
                  DropdownMenuItem(value: 'Tersedia', child: Text('Tersedia')),
                  DropdownMenuItem(value: 'Dijadwalkan', child: Text('Dijadwalkan')),
                  DropdownMenuItem(value: 'Berakhir', child: Text('Berakhir')),
                ],
                onChanged: (value) => setDialogState(
                  () => selectedStatus = value ?? 'Semua status',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: subjects.contains(selectedSubject)
                    ? selectedSubject
                    : 'Semua mapel',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Mata pelajaran'),
                items: subjects
                    .map((subject) => DropdownMenuItem(
                          value: subject,
                          child: Text(subject, overflow: TextOverflow.ellipsis),
                        ))
                    .toList(),
                onChanged: (value) => setDialogState(
                  () => selectedSubject = value ?? 'Semua mapel',
                ),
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
    if (!mounted || result == null) return;
    setState(() {
      _statusFilter = result['status'] ?? 'Semua status';
      _subjectFilter = result['subject'] ?? 'Semua mapel';
    });
  }

  @override
  Widget build(BuildContext context) {
    final studentName = _profile['full_name'] as String? ?? 'Peserta';
    final now = DateTime.now().toUtc().add(const Duration(hours: 7));
    final greeting = DateFormat('EEEE, dd MMMM yyyy', 'id_ID').format(now);
    final greetingText = _greetingForHour(now.hour);
    final classExams = _exams.where((exam) {
      final targetClass = exam['class_name'] as String?;
      final studentClass = _profile['class_name']?.toString() ?? '';
      return BackendService.classCanTakeExam(targetClass, studentClass);
    }).toList();
    final availableExams = classExams.where((exam) {
      final statusMatches = _statusFilter == 'Semua status' ||
          _examStatus(exam) == _statusFilter;
      final subjectMatches = _subjectFilter == 'Semua mapel' ||
          (exam['subject']?.toString() ?? 'Umum') == _subjectFilter;
      return statusMatches && subjectMatches;
    }).toList();

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _confirmBackToLogin();
      },
      child: Scaffold(
      // Header sekolah dan tombol Profil dihilangkan. Ikon ubah password
      // serta Keluar berada sejajar dengan sapaan peserta.
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [Text(_error!, textAlign: TextAlign.center), const SizedBox(height: 12), FilledButton(onPressed: _loadDashboard, child: const Text('Coba lagi'))])))
              : RefreshIndicator(
                  onRefresh: _loadDashboard,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Image.asset('assets/avatar_default.png', width: 48, height: 48),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$greetingText, $studentName',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${_profile['class_name'] ?? 'Peserta'} • $greeting',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.black54, fontSize: 10),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 2),
                          IconButton(
                            onPressed: _openChangePassword,
                            tooltip: 'Ubah password',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(width: 34, height: 40),
                            icon: const Icon(Icons.lock_reset_outlined, size: 23),
                          ),
                          IconButton(
                            onPressed: _logout,
                            tooltip: 'Keluar',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(width: 34, height: 40),
                            icon: const Icon(Icons.logout_outlined, size: 23),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(18, 17, 18, 17),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFF222222), width: 1.2),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$greetingText, selamat datang di halaman tes',
                              style: const TextStyle(fontSize: 15, color: Color(0xFF73777D)),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _profile['school_name']?.toString().trim().isNotEmpty == true
                                  ? _profile['school_name'].toString()
                                  : AppBranding.fallbackSchoolName,
                              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: Color(0xFF151A22)),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '${AppBranding.appName} • ${_profile['class_name'] ?? 'Peserta'}',
                              style: const TextStyle(fontSize: 12, color: Colors.black54),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Expanded(child: Text('Daftar Tes/Ujian', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                          OutlinedButton.icon(
                            onPressed: () => _showExamFilter(classExams),
                            icon: const Icon(Icons.filter_list, size: 17),
                            label: const Text('Filter'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.black87,
                              side: const BorderSide(color: Colors.black87),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ],
                      ),
                      if (availableExams.isEmpty)
                        _EmptyCard(
                          message: classExams.isEmpty
                              ? 'Belum ada ujian yang tersedia untuk akun ini.'
                              : 'Tidak ada ujian yang sesuai dengan filter. Ubah filter untuk melihat ujian lainnya.',
                        )
                      else
                        ...availableExams.map((exam) => _ExamCard(
                              exam: exam,
                              status: _examStatus(exam),
                              hasSubmitted: _hasSubmittedAttempt(exam['id'] as String),
                              hasActive: _hasActiveAttempt(exam['id'] as String),
                              onTap: () {
                                if (_hasSubmittedAttempt(exam['id'] as String) && exam['allow_retake'] != true) {
                                  _openLatestResult(exam);
                                } else {
                                  _openExamDetail(exam);
                                }
                              },
                            )),
                      const SizedBox(height: 26),
                      _sectionHeading('Penugasan'),
                      const _EmptyCard(message: 'Belum ada penugasan tambahan dari guru.'),
                      const SizedBox(height: 26),
                      _sectionHeading('Ruang Diskusi'),
                      const _EmptyCard(message: 'Ruang diskusi sekolah belum diaktifkan.'),
                    ],
                  ),
                ),
      ),
    );
  }

  Widget _sectionHeading(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      );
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
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: statusColor, width: 1.3),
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
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    done ? 'Selesai' : statusLabel,
                    style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'ID: ${exam['id'] ?? '-'}',
              style: const TextStyle(color: Colors.black54, fontSize: 11),
            ),
            const SizedBox(height: 5),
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
                  height: 46,
                  child: FilledButton(
                    onPressed: scoreHidden ? null : onTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: scoreHidden ? const Color(0xFF9DA3AD) : const Color(0xFF247A36),
                      disabledBackgroundColor: const Color(0xFF9DA3AD),
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                    ),
                    child: Text(scoreHidden ? 'Nilai tidak dapat dilihat' : 'Lihat Nilai'),
                  ),
                ),
              )
            else if (!ended)
              Padding(
                padding: const EdgeInsets.only(top: 13),
                child: SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton(
                    onPressed: onTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF247A36),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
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
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE5EAF1))),
      child: Text(message, style: const TextStyle(color: Colors.black54, fontSize: 12)),
    );
  }
}
