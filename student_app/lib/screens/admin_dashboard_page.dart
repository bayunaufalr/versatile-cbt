import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../services/backend_service.dart';
import '../utils/admin_role_labels.dart';
import '../widgets/question_content.dart';
import 'admin_workspace_page.dart';

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key, required this.profile});
  final Map<String, dynamic> profile;

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  late final List<String> _subjects;
  late final Query<Map<String, dynamic>> _attemptQuery;
  late final Query<Map<String, dynamic>> _examQuery;
  bool _leaving = false;

  bool get _isTeacher => widget.profile['role'] == 'teacher';
  String get _displayName => administratorDisplayName(
    widget.profile['full_name']?.toString(),
    role: widget.profile['role']?.toString(),
  );

  String get _roleLabel =>
      administratorRoleLabel(widget.profile['role']?.toString());

  @override
  void initState() {
    super.initState();
    _subjects = List<String>.from(
      widget.profile['subjects'] ?? const <String>[],
    );
    final schoolCode = widget.profile['school_code'];
    Query<Map<String, dynamic>> attempts = FirebaseFirestore.instance
        .collection('attempts')
        .where('schoolCode', isEqualTo: schoolCode);
    Query<Map<String, dynamic>> exams = FirebaseFirestore.instance
        .collection('exams')
        .where('schoolCode', isEqualTo: schoolCode);
    if (_isTeacher && _subjects.isNotEmpty) {
      final permitted = _subjects.take(30).toList();
      attempts = attempts.where('subject', whereIn: permitted);
      exams = exams.where('subject', whereIn: permitted);
    }
    _attemptQuery = attempts;
    _examQuery = exams;
  }

  Future<void> _confirmLogout() async {
    if (_leaving) return;
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Keluar dari akun administrator?'),
        content: const Text('Anda akan kembali ke halaman login.'),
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
    if (answer != true || !mounted) return;
    setState(() => _leaving = true);
    await FirebaseAuth.instance.signOut();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
  }

  Future<void> _forceEnd(String attemptId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Akhiri ujian siswa?'),
        content: const Text(
          'Sesi akan dihentikan dan siswa tidak dapat melanjutkan percobaan ini.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('BATAL'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('AKHIRI UJIAN'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await BackendService.forceEndAttempt(attemptId: attemptId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Perintah mengakhiri ujian berhasil dikirim.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengakhiri ujian: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isTeacher && _subjects.isEmpty) {
      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) _confirmLogout();
        },
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Dashboard Guru'),
            actions: [
              IconButton(
                onPressed: _confirmLogout,
                icon: const Icon(Icons.logout),
              ),
            ],
          ),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Akun guru belum diberi mata pelajaran. Hubungi Administrator.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _confirmLogout();
      },
      child: DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _displayName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  _roleLabel,
                  style: const TextStyle(
                    fontSize: 10,
                    letterSpacing: 1,
                    color: Colors.black54,
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Keluar',
                onPressed: _confirmLogout,
                icon: const Icon(Icons.logout),
              ),
            ],
            bottom: const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(
                  icon: Icon(Icons.monitor_heart_outlined),
                  text: 'Pantau siswa',
                ),
                Tab(icon: Icon(Icons.history), text: 'Riwayat'),
                Tab(
                  icon: Icon(Icons.assignment_outlined),
                  text: 'Ujian & pratinjau',
                ),
                Tab(
                  icon: Icon(Icons.admin_panel_settings_outlined),
                  text: 'Kelola & nilai',
                ),
              ],
            ),
          ),
          body: TabBarView(
            children: [
              _LiveAttemptsTab(query: _attemptQuery, onForceEnd: _forceEnd),
              _HistoryTab(query: _attemptQuery),
              _ExamListTab(query: _examQuery),
              AdminWorkspacePage(profile: widget.profile),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveAttemptsTab extends StatelessWidget {
  const _LiveAttemptsTab({required this.query, required this.onForceEnd});
  final Query<Map<String, dynamic>> query;
  final Future<void> Function(String) onForceEnd;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _MessageState(
            'Tidak dapat memuat pemantauan: ${snapshot.error}',
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final active =
            snapshot.data!.docs
                .where((doc) => doc.data()['status'] == 'in_progress')
                .toList()
              ..sort(
                (a, b) => _date(
                  b.data()['startedAt'],
                ).compareTo(_date(a.data()['startedAt'])),
              );
        if (active.isEmpty) {
          return const _MessageState(
            'Belum ada siswa yang sedang mengerjakan ujian.',
          );
        }
        return ListView(
          padding: const EdgeInsets.all(14),
          children: [
            _MetricCard(
              title: 'Siswa sedang mengerjakan',
              value: '${active.length}',
              subtitle: 'Data berubah otomatis saat aktivitas tersinkronisasi.',
            ),
            const SizedBox(height: 10),
            ...active.map(
              (doc) => _ActiveAttemptCard(
                attemptId: doc.id,
                data: doc.data(),
                onForceEnd: () => onForceEnd(doc.id),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ActiveAttemptCard extends StatelessWidget {
  const _ActiveAttemptCard({
    required this.attemptId,
    required this.data,
    required this.onForceEnd,
  });

  final String attemptId;
  final Map<String, dynamic> data;
  final VoidCallback onForceEnd;

  @override
  Widget build(BuildContext context) {
    final activity = FirebaseFirestore.instance
        .collection('attempts')
        .doc(attemptId)
        .collection('activity');
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE0E7EF)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _showFullStudentLog(
                      context,
                      attemptId: attemptId,
                      data: data,
                      activity: activity,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              data['studentName']?.toString() ?? 'Siswa',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: warnaUtama,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          const Icon(
                            Icons.open_in_new,
                            size: 14,
                            color: warnaUtama,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const Chip(
                  label: Text('MENGERJAKAN', style: TextStyle(fontSize: 9)),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            Text(
              '${data['className'] ?? '-'} • ${data['subject'] ?? '-'}',
              style: const TextStyle(color: Colors.black54, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Text(
              'Ujian: ${data['examTitle'] ?? '-'}',
              style: const TextStyle(fontSize: 12),
            ),
            Text(
              'Pembuat: ${data['createdByName'] ?? 'Guru/Admin'}',
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
            Text(
              'Mulai: ${_dateLabel(data['startedAt'])}',
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
            Row(
              children: [
                const Text('Sisa waktu: ', style: TextStyle(fontSize: 12)),
                _RemainingTime(deadline: _date(data['deadlineAt'])),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _showFullStudentLog(
                context,
                attemptId: attemptId,
                data: data,
                activity: activity,
              ),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('Buka log lengkap siswa'),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onForceEnd,
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('Akhiri ujian siswa'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.red.shade700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showFullStudentLog(
  BuildContext context, {
  required String attemptId,
  required Map<String, dynamic> data,
  required CollectionReference<Map<String, dynamic>> activity,
}) async {
  final riskEvents = {
    'app_inactive',
    'app_background',
    'app_detached',
    'app_hidden',
    'overlay_touch_detected',
    'screen_capture_detected',
  };
  final labels = <String, String>{
    'question_open': 'Membuka nomor soal',
    'question_duration': 'Durasi mengerjakan soal',
    'heartbeat': 'Sinyal aktif berkala',
    'app_resumed': 'Kembali ke aplikasi',
    'app_inactive': 'Aplikasi kehilangan fokus',
    'app_background': 'Aplikasi masuk latar belakang',
    'app_detached': 'Aktivitas aplikasi terputus',
    'app_hidden': 'Jendela aplikasi tersembunyi',
    'overlay_touch_detected':
        'Sentuhan terhalang overlay/jendela di atas aplikasi',
    'screen_capture_detected': 'Sistem mendeteksi pengambilan screenshot',
    'student_submitted': 'Siswa mengumpulkan ujian',
    'admin_force_ended': 'Ujian dihentikan administrator',
  };

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    builder: (sheetContext) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .92,
      minChildSize: .55,
      builder: (context, controller) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data['studentName']?.toString() ?? 'Siswa',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '${data['studentNumber'] ?? '-'} • ${data['className'] ?? '-'} • ${data['subject'] ?? '-'}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Bersihkan seluruh log',
                  icon: const Icon(
                    Icons.delete_sweep_outlined,
                    color: Colors.red,
                  ),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('Bersihkan log siswa?'),
                        content: const Text(
                          'Seluruh catatan aktivitas pada percobaan ini akan dihapus. Tindakan ini tidak dapat dibatalkan.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(dialogContext, false),
                            child: const Text('BATAL'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            child: const Text('HAPUS LOG'),
                          ),
                        ],
                      ),
                    );
                    if (confirm != true) return;
                    try {
                      final docs = await activity.get();
                      for (
                        var start = 0;
                        start < docs.docs.length;
                        start += 400
                      ) {
                        final batch = FirebaseFirestore.instance.batch();
                        for (final doc in docs.docs.skip(start).take(400)) {
                          batch.delete(doc.reference);
                        }
                        await batch.commit();
                      }
                      if (sheetContext.mounted) {
                        ScaffoldMessenger.of(sheetContext).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Log aktivitas berhasil dibersihkan.',
                            ),
                          ),
                        );
                      }
                    } catch (error) {
                      if (sheetContext.mounted) {
                        ScaffoldMessenger.of(sheetContext).showSnackBar(
                          SnackBar(
                            content: Text('Gagal membersihkan log: $error'),
                          ),
                        );
                      }
                    }
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: activity
                  .orderBy('createdAt', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _MessageState(
                    'Log tidak dapat dibaca: ${snapshot.error}',
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snapshot.data!.docs;
                if (docs.isEmpty) {
                  return const _MessageState(
                    'Belum ada log aktivitas pada percobaan ini.',
                  );
                }
                final events = docs.map((doc) => doc.data()).toList();
                final chronologicalDocs = docs.reversed.toList();
                final durationMap = <String, int>{};
                for (var index = 0; index < chronologicalDocs.length; index++) {
                  final currentDoc = chronologicalDocs[index];
                  final current = currentDoc.data();
                  if (current['eventType'] != 'question_open') continue;
                  QueryDocumentSnapshot<Map<String, dynamic>>? nextQuestion;
                  for (final candidate in chronologicalDocs.skip(index + 1)) {
                    if (candidate.data()['eventType'] == 'question_open') {
                      nextQuestion = candidate;
                      break;
                    }
                  }
                  if (nextQuestion == null) continue;
                  final seconds = _date(
                    nextQuestion.data()['createdAt'],
                  ).difference(_date(current['createdAt'])).inSeconds;
                  durationMap[currentDoc.id] = seconds.clamp(0, 86400);
                }
                final flagged = events
                    .where((event) => riskEvents.contains(event['eventType']))
                    .length;
                return ListView(
                  controller: controller,
                  padding: const EdgeInsets.all(14),
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Chip(label: Text('${docs.length} log')),
                        Chip(
                          label: Text('$flagged indikasi perlu ditinjau'),
                          backgroundColor: flagged > 0
                              ? const Color(0xFFFFE5E5)
                              : const Color(0xFFE8F5E9),
                          side: BorderSide.none,
                          labelStyle: TextStyle(
                            color: flagged > 0
                                ? Colors.red.shade900
                                : Colors.green.shade900,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      'IP publik: ${events.firstWhere((event) => event['publicIp'] != null, orElse: () => <String, dynamic>{})['publicIp'] ?? 'Belum tersedia / belum disetujui'}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    Text(
                      'Perkiraan lokasi: ${events.firstWhere((event) => event['approxLocation'] != null, orElse: () => <String, dynamic>{})['approxLocation'] ?? 'Belum tersedia'}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    Text(
                      'ISP / jaringan: ${events.firstWhere((event) => event['isp'] != null, orElse: () => <String, dynamic>{})['isp'] ?? 'Belum tersedia'}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    Text(
                      'Perangkat: ${events.firstWhere((event) => event['deviceModel'] != null, orElse: () => <String, dynamic>{})['deviceManufacturer'] ?? ''} ${events.firstWhere((event) => event['deviceModel'] != null, orElse: () => <String, dynamic>{})['deviceModel'] ?? events.firstWhere((event) => event['platform'] != null, orElse: () => <String, dynamic>{})['platform'] ?? '-'}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    Text(
                      'Sistem operasi: ${events.firstWhere((event) => event['androidRelease'] != null, orElse: () => <String, dynamic>{})['androidRelease'] ?? events.firstWhere((event) => event['osVersion'] != null, orElse: () => <String, dynamic>{})['osVersion'] ?? '-'}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    const Text(
                      'Lokasi dari IP adalah perkiraan jaringan, bukan GPS.',
                      style: TextStyle(fontSize: 10, color: Colors.black54),
                    ),
                    const SizedBox(height: 8),
                    ...docs.asMap().entries.map((entry) {
                      final log = entry.value.data();
                      final event = log['eventType']?.toString() ?? 'unknown';
                      final risky = riskEvents.contains(event);
                      final duration =
                          log['durationSeconds'] ?? durationMap[entry.value.id];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: risky
                              ? const Color(0xFFFFF0F0)
                              : const Color(0xFFF5F8FC),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: risky
                                ? const Color(0xFFE3A1A1)
                                : const Color(0xFFE0E7EF),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              risky
                                  ? Icons.warning_amber_rounded
                                  : Icons.circle,
                              size: 17,
                              color: risky ? Colors.red.shade700 : warnaUtama,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    labels[event] ?? event,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: risky
                                          ? Colors.red.shade900
                                          : Colors.black87,
                                    ),
                                  ),
                                  Text(
                                    '${_dateLabel(log['createdAt'])} • Soal ${log['questionOrdinal'] ?? '-'} • ID ${log['questionId'] ?? '-'}${duration != null ? ' • Durasi ${duration}s' : ''}',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Colors.black54,
                                    ),
                                  ),
                                  if (risky)
                                    const Text(
                                      'Indikasi, bukan bukti pasti kecurangan.',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.red,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _HistoryTab extends StatelessWidget {
  const _HistoryTab({required this.query});
  final Query<Map<String, dynamic>> query;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _MessageState('Tidak dapat memuat riwayat: ${snapshot.error}');
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs =
            snapshot.data!.docs
                .where((doc) => doc.data()['status'] != 'in_progress')
                .toList()
              ..sort(
                (a, b) =>
                    _date(
                      b.data()['submittedAt'] ??
                          b.data()['endedAt'] ??
                          b.data()['startedAt'],
                    ).compareTo(
                      _date(
                        a.data()['submittedAt'] ??
                            a.data()['endedAt'] ??
                            a.data()['startedAt'],
                      ),
                    ),
              );
        if (docs.isEmpty) {
          return const _MessageState(
            'Belum ada riwayat pengumpulan atau penghentian ujian.',
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(14),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data();
            return Card(
              elevation: 0,
              color: Colors.white,
              child: ListTile(
                title: Text(
                  data['studentName']?.toString() ?? 'Siswa',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${data['className'] ?? '-'} • ${data['subject'] ?? '-'}\n${data['examTitle'] ?? '-'}\nMulai: ${_dateLabel(data['startedAt'])}',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: Text(
                  data['status'] == 'submitted'
                      ? 'Dikumpulkan'
                      : data['status'] == 'force_ended'
                      ? 'Dihentikan'
                      : data['status'].toString(),
                  style: const TextStyle(fontSize: 10),
                ),
                isThreeLine: true,
              ),
            );
          },
        );
      },
    );
  }
}

class _ExamListTab extends StatelessWidget {
  const _ExamListTab({required this.query});
  final Query<Map<String, dynamic>> query;

  Future<void> _preview(
    BuildContext context,
    String examId,
    Map<String, dynamic> exam,
  ) async {
    try {
      final questions = await FirebaseFirestore.instance
          .collection('exams')
          .doc(examId)
          .collection('questions')
          .orderBy('ordinal')
          .get();
      final keys = await FirebaseFirestore.instance
          .collection('exams')
          .doc(examId)
          .collection('answerKeys')
          .get();
      final keyMap = {for (final doc in keys.docs) doc.id: doc.data()};
      if (!context.mounted) return;

      final practiceAnswers = <String, String>{};
      var checked = false;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, setPracticeState) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: .88,
            minChildSize: .55,
            builder: (context, controller) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        exam['title']?.toString() ?? 'Pratinjau soal',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Mode latihan administrator. Pilihan hanya disimpan sementara di perangkat ini, bukan sebagai nilai peserta.',
                        style: TextStyle(
                          color: Colors.black54,
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                      if (checked) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Hasil latihan: ${questions.docs.where((doc) => practiceAnswers[doc.id] == keyMap[doc.id]?['correctOption']).length} dari ${questions.docs.length} benar',
                          style: const TextStyle(
                            color: warnaUtama,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    controller: controller,
                    itemCount: questions.docs.length,
                    padding: const EdgeInsets.all(14),
                    itemBuilder: (context, index) {
                      final qdoc = questions.docs[index];
                      final q = qdoc.data();
                      final key = keyMap[qdoc.id] ?? <String, dynamic>{};
                      final options = Map<String, dynamic>.from(
                        q['options'] ?? const {},
                      );
                      final selected = practiceAnswers[qdoc.id];
                      final correct = key['correctOption']?.toString();
                      return Card(
                        elevation: 0,
                        color: const Color(0xFFF5F8FC),
                        child: Padding(
                          padding: const EdgeInsets.all(13),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Soal ${q['ordinal'] ?? index + 1} • ID ${qdoc.id}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 11,
                                ),
                              ),
                              const SizedBox(height: 6),
                              QuestionContent(
                                text: q['prompt']?.toString() ?? '',
                                imageData: q['imageData']?.toString(),
                                imageUrl: q['imageUrl']?.toString(),
                              ),
                              const SizedBox(height: 8),
                              ...['A', 'B', 'C', 'D', 'E'].map((letter) {
                                final chosen = selected == letter;
                                final isCorrect = correct == letter;
                                final color = checked && isCorrect
                                    ? const Color(0xFFE7F4EA)
                                    : chosen
                                    ? const Color(0xFFE4EFFB)
                                    : Colors.white;
                                return InkWell(
                                  onTap: checked
                                      ? null
                                      : () => setPracticeState(
                                          () =>
                                              practiceAnswers[qdoc.id] = letter,
                                        ),
                                  borderRadius: BorderRadius.circular(7),
                                  child: Container(
                                    width: double.infinity,
                                    margin: const EdgeInsets.only(top: 5),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color,
                                      borderRadius: BorderRadius.circular(7),
                                      border: Border.all(
                                        color: chosen
                                            ? warnaUtama
                                            : const Color(0xFFE0E6ED),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: QuestionContent(
                                            text:
                                                '($letter) ${options[letter] ?? ''}',
                                            fontSize: 12,
                                            textAlign: TextAlign.left,
                                          ),
                                        ),
                                        if (checked && chosen)
                                          Text(
                                            isCorrect
                                                ? 'Benar'
                                                : 'Pilihan Anda',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: isCorrect
                                                  ? const Color(0xFF27834A)
                                                  : warnaUtama,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                              if (checked &&
                                  (key['explanation'] ?? '')
                                      .toString()
                                      .trim()
                                      .isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Pembahasan: ${key['explanation']}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.black54,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: questions.docs.isEmpty
                            ? null
                            : () => setPracticeState(() => checked = !checked),
                        child: Text(
                          checked ? 'Ulangi latihan' : 'Periksa jawaban',
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Pratinjau gagal dibuka: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _MessageState(
            'Tidak dapat memuat daftar ujian: ${snapshot.error}',
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs
          ..sort(
            (a, b) => (a.data()['title'] ?? '').toString().compareTo(
              (b.data()['title'] ?? '').toString(),
            ),
          );
        if (docs.isEmpty) {
          return const _MessageState(
            'Belum ada ujian pada mapel yang dapat diakses.',
          );
        }
        return ListView(
          padding: const EdgeInsets.all(14),
          children: docs.map((doc) {
            final exam = doc.data();
            return Card(
              elevation: 0,
              color: Colors.white,
              child: ListTile(
                title: Text(
                  exam['title']?.toString() ?? 'Ujian',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  '${exam['subject'] ?? '-'} • ${exam['className'] ?? 'Semua kelas'}\nDurasi ${exam['durationMinutes'] ?? '-'} menit • Minimal ${exam['minimumDurationMinutes'] ?? 70} menit',
                  style: const TextStyle(fontSize: 11),
                ),
                isThreeLine: true,
                trailing: IconButton(
                  tooltip: 'Coba soal sendiri',
                  onPressed: () => _preview(context, doc.id, exam),
                  icon: const Icon(
                    Icons.visibility_outlined,
                    color: warnaUtama,
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _RemainingTime extends StatefulWidget {
  const _RemainingTime({required this.deadline});
  final DateTime deadline;
  @override
  State<_RemainingTime> createState() => _RemainingTimeState();
}

class _RemainingTimeState extends State<_RemainingTime> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = widget.deadline
        .difference(DateTime.now())
        .inSeconds
        .clamp(0, 999999);
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final rest = seconds % 60;
    return Text(
      '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}',
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: warnaUtama,
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.value,
    required this.subtitle,
  });
  final String title;
  final String value;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Card(
    color: const Color(0xFFEAF2FB),
    elevation: 0,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 11)),
          Text(
            value,
            style: const TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w800,
              color: warnaUtama,
            ),
          ),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 10, color: Colors.black54),
          ),
        ],
      ),
    ),
  );
}

class _MessageState extends StatelessWidget {
  const _MessageState(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(26),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.black54, height: 1.5),
      ),
    ),
  );
}

DateTime _date(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) {
    return DateTime.tryParse(value)?.toLocal() ?? DateTime.now();
  }
  return DateTime.now();
}

String _dateLabel(dynamic value) {
  if (value == null) return '-';
  final date = _date(value).toLocal();
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  final h = date.hour.toString().padLeft(2, '0');
  final min = date.minute.toString().padLeft(2, '0');
  final sec = date.second.toString().padLeft(2, '0');
  return '$d-$m-$y $h:$min:$sec';
}
