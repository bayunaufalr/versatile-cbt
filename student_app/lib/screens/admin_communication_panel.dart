import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../services/backend_service.dart';

class AdminCommunicationPanel extends StatelessWidget {
  const AdminCommunicationPanel({super.key, required this.profile});

  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          const Material(
            color: Colors.white,
            child: TabBar(
              isScrollable: true,
              tabs: [
                Tab(icon: Icon(Icons.assignment_outlined), text: 'Penugasan'),
                Tab(
                  icon: Icon(Icons.notifications_outlined),
                  text: 'Notifikasi',
                ),
                Tab(icon: Icon(Icons.forum_outlined), text: 'Diskusi'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                _AssignmentAdminTab(profile: profile),
                _NotificationAdminTab(profile: profile),
                _DiscussionAdminTab(profile: profile),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AssignmentAdminTab extends StatelessWidget {
  const _AssignmentAdminTab({required this.profile});

  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    final schoolCode = (profile['school_code']?.toString() ?? '')
        .trim()
        .toUpperCase();
    final role = profile['role']?.toString() ?? '';
    final subjects = List<String>.from(profile['subjects'] ?? const []);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AdminContentForm(
            kind: _AdminContentKind.assignment,
            schoolCode: schoolCode,
          ),
          const SizedBox(height: 18),
          const Text(
            'Penugasan yang diterbitkan',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: BackendService.watchStaffAssignments(
              schoolCode: schoolCode,
              role: role,
              subjects: subjects,
            ),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _CommunicationMessage(
                  'Penugasan tidak dapat dimuat: ${snapshot.error}',
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) {
                return const _CommunicationMessage(
                  'Belum ada penugasan yang diterbitkan.',
                );
              }
              return Column(
                children: docs.map((doc) {
                  final data = doc.data();
                  return Card(
                    color: Colors.white,
                    elevation: 0,
                    child: ListTile(
                      title: Text(
                        data['title']?.toString() ?? 'Penugasan',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '${data['subject'] ?? 'Umum'} • ${data['createdByName'] ?? 'Guru'}\nKelas: ${(data['targetClasses'] as List? ?? const []).join(', ')}',
                      ),
                      isThreeLine: true,
                      trailing: const Icon(Icons.rate_review_outlined),
                      onTap: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.white,
                        builder: (_) => _AssignmentReviewSheet(
                          assignmentId: doc.id,
                          assignment: data,
                          schoolCode: schoolCode,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AssignmentReviewSheet extends StatelessWidget {
  const _AssignmentReviewSheet({
    required this.assignmentId,
    required this.assignment,
    required this.schoolCode,
  });

  final String assignmentId;
  final Map<String, dynamic> assignment;
  final String schoolCode;

  @override
  Widget build(BuildContext context) {
    final subject = assignment['subject']?.toString() ?? '';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 22),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.82,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Penilaian: ${assignment['title'] ?? 'Penugasan'}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text('$subject • ${assignment['createdByName'] ?? 'Guru'}'),
              const Divider(height: 22),
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: BackendService.watchAssignmentSubmissions(
                    assignmentId: assignmentId,
                    schoolCode: schoolCode,
                    subject: subject,
                  ),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return _CommunicationMessage(
                        'Pengumpulan tidak dapat dimuat: ${snapshot.error}',
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final docs = snapshot.data!.docs;
                    if (docs.isEmpty) {
                      return const _CommunicationMessage(
                        'Belum ada siswa yang mengumpulkan tugas.',
                      );
                    }
                    return ListView.separated(
                      itemCount: docs.length,
                      separatorBuilder: (_, index) => const SizedBox(height: 9),
                      itemBuilder: (context, index) {
                        final doc = docs[index];
                        return _GradeSubmissionCard(
                          submissionId: doc.id,
                          submission: doc.data(),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GradeSubmissionCard extends StatefulWidget {
  const _GradeSubmissionCard({
    required this.submissionId,
    required this.submission,
  });

  final String submissionId;
  final Map<String, dynamic> submission;

  @override
  State<_GradeSubmissionCard> createState() => _GradeSubmissionCardState();
}

class _GradeSubmissionCardState extends State<_GradeSubmissionCard> {
  late final TextEditingController _gradeController;
  late final TextEditingController _feedbackController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _gradeController = TextEditingController(
      text: (widget.submission['grade'] ?? '').toString(),
    );
    _feedbackController = TextEditingController(
      text: widget.submission['feedback']?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _gradeController.dispose();
    _feedbackController.dispose();
    super.dispose();
  }

  Future<void> _downloadAttachment(Map attachment) async {
    try {
      final bytes = await BackendService.downloadAssignmentAttachment(
        submissionId: widget.submissionId,
        attachmentId: attachment['id']?.toString() ?? '',
      );
      final outputFile = await FilePicker.saveFile(
        dialogTitle: 'Simpan lampiran tugas',
        fileName: attachment['name']?.toString() ?? 'lampiran',
        bytes: bytes,
      );
      if (!mounted || outputFile == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lampiran berhasil disiapkan.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Lampiran gagal diunduh: $error')));
    }
  }

  Future<void> _saveGrade() async {
    final grade = num.tryParse(_gradeController.text.trim());
    if (grade == null || grade < 0 || grade > 100) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nilai harus berupa angka 0 sampai 100.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await BackendService.gradeAssignmentSubmission(
        submissionId: widget.submissionId,
        grade: grade,
        feedback: _feedbackController.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Penilaian tugas berhasil disimpan.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Penilaian gagal disimpan: $error')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final studentName = widget.submission['studentName']?.toString() ?? 'Siswa';
    final className = widget.submission['className']?.toString() ?? '-';
    return Card(
      elevation: 0,
      color: const Color(0xFFF8FAFD),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$studentName • $className',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            SelectableText(
              widget.submission['answerText']?.toString() ??
                  '(Tidak ada jawaban)',
            ),
            if ((widget.submission['attachments'] as List? ?? const [])
                .isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'Lampiran siswa',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              ...((widget.submission['attachments'] as List).whereType<Map>().map(
                (attachment) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.attach_file),
                  title: Text(attachment['name']?.toString() ?? 'Lampiran'),
                  subtitle: Text(
                    '${(((attachment['sizeBytes'] as num?)?.toInt() ?? 0) / (1024 * 1024)).toStringAsFixed(2)} MB',
                  ),
                  trailing: IconButton(
                    tooltip: 'Unduh lampiran',
                    onPressed: () => _downloadAttachment(attachment),
                    icon: const Icon(Icons.download_outlined),
                  ),
                ),
              )),
            ],
            const SizedBox(height: 10),
            TextFormField(
              controller: _gradeController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Nilai (0–100)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _feedbackController,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Umpan balik',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 9),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _saving ? null : _saveGrade,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: const Text('Simpan nilai'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotificationAdminTab extends StatelessWidget {
  const _NotificationAdminTab({required this.profile});

  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    final schoolCode = (profile['school_code']?.toString() ?? '')
        .trim()
        .toUpperCase();
    final role = profile['role']?.toString() ?? '';
    final subjects = List<String>.from(profile['subjects'] ?? const []);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AdminContentForm(
            kind: _AdminContentKind.notification,
            schoolCode: schoolCode,
          ),
          const SizedBox(height: 18),
          const Text(
            'Notifikasi yang diterbitkan',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: BackendService.watchStaffNotifications(
              schoolCode: schoolCode,
              role: role,
              subjects: subjects,
            ),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _CommunicationMessage(
                  'Notifikasi tidak dapat dimuat: ${snapshot.error}',
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) {
                return const _CommunicationMessage(
                  'Belum ada notifikasi yang diterbitkan.',
                );
              }
              return Column(
                children: docs.map((doc) {
                  final data = doc.data();
                  return Card(
                    color: Colors.white,
                    elevation: 0,
                    child: ListTile(
                      leading: const Icon(Icons.notifications_outlined),
                      title: Text(data['title']?.toString() ?? 'Notifikasi'),
                      subtitle: Text(
                        '${data['subject'] ?? 'Umum'} • ${(data['targetClasses'] as List? ?? const []).join(', ')}\n${data['message'] ?? ''}',
                      ),
                      isThreeLine: true,
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DiscussionAdminTab extends StatelessWidget {
  const _DiscussionAdminTab({required this.profile});

  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    final schoolCode = (profile['school_code']?.toString() ?? '')
        .trim()
        .toUpperCase();
    final role = profile['role']?.toString() ?? '';
    final subjects = List<String>.from(profile['subjects'] ?? const []);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AdminContentForm(
            kind: _AdminContentKind.discussion,
            schoolCode: schoolCode,
          ),
          const SizedBox(height: 18),
          const Text(
            'Ruang diskusi',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: BackendService.watchStaffDiscussionRooms(
              schoolCode: schoolCode,
              role: role,
              subjects: subjects,
            ),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _CommunicationMessage(
                  'Ruang diskusi tidak dapat dimuat: ${snapshot.error}',
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) {
                return const _CommunicationMessage('Belum ada ruang diskusi.');
              }
              return Column(
                children: docs.map((doc) {
                  final data = doc.data();
                  return Card(
                    color: Colors.white,
                    elevation: 0,
                    child: ListTile(
                      leading: const Icon(Icons.forum_outlined),
                      title: Text(data['title']?.toString() ?? 'Diskusi'),
                      subtitle: Text(
                        '${data['subject'] ?? 'Umum'} • ${(data['targetClasses'] as List? ?? const []).join(', ')}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => _StaffDiscussionPage(
                            roomId: doc.id,
                            room: data,
                            profile: profile,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _StaffDiscussionPage extends StatefulWidget {
  const _StaffDiscussionPage({
    required this.roomId,
    required this.room,
    required this.profile,
  });

  final String roomId;
  final Map<String, dynamic> room;
  final Map<String, dynamic> profile;

  @override
  State<_StaffDiscussionPage> createState() => _StaffDiscussionPageState();
}

class _StaffDiscussionPageState extends State<_StaffDiscussionPage> {
  final TextEditingController _messageController = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || _messageController.text.trim().isEmpty) return;
    setState(() => _sending = true);
    try {
      await BackendService.sendDiscussionMessage(
        roomId: widget.roomId,
        message: _messageController.text,
      );
      if (!mounted) return;
      _messageController.clear();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Balasan gagal dikirim: $error')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.room['title']?.toString() ?? 'Diskusi'),
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: BackendService.watchDiscussionMessages(widget.roomId),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _CommunicationMessage(
                    'Pesan tidak dapat dimuat: ${snapshot.error}',
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snapshot.data!.docs;
                if (docs.isEmpty) {
                  return const _CommunicationMessage(
                    'Belum ada pesan. Kirim pesan pertama untuk memulai diskusi.',
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: docs.length,
                  itemBuilder: (context, index) {
                    final data = docs[index].data();
                    final isMine =
                        data['authorId'] == widget.profile['user_id'];
                    return Align(
                      alignment: isMine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 340),
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: isMine
                              ? const Color(0xFFE6EEFF)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              data['authorName']?.toString() ?? 'Pengguna',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(data['message']?.toString() ?? ''),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: 'Balas diskusi...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminContentForm extends StatefulWidget {
  const _AdminContentForm({required this.kind, required this.schoolCode});

  final _AdminContentKind kind;
  final String schoolCode;

  @override
  State<_AdminContentForm> createState() => _AdminContentFormState();
}

enum _AdminContentKind { assignment, notification, discussion }

class _AdminContentFormState extends State<_AdminContentForm> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _subjectController = TextEditingController();
  final _classesController = TextEditingController();
  final _maxFileSizeController = TextEditingController(text: '2');
  DateTime _dueAt = DateTime.now().add(const Duration(days: 7));
  bool _saving = false;

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _subjectController.dispose();
    _classesController.dispose();
    _maxFileSizeController.dispose();
    super.dispose();
  }

  String get _heading => switch (widget.kind) {
    _AdminContentKind.assignment => 'Buat penugasan',
    _AdminContentKind.notification => 'Kirim notifikasi',
    _AdminContentKind.discussion => 'Buat ruang diskusi',
  };

  Future<void> _chooseDueDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _dueAt,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _dueAt = DateTime(selected.year, selected.month, selected.day, 23, 59);
    });
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      switch (widget.kind) {
        case _AdminContentKind.assignment:
          await BackendService.createAssignment(
            schoolCode: widget.schoolCode,
            title: _titleController.text,
            description: _descriptionController.text,
            subject: _subjectController.text,
            targetClasses: _classesController.text,
            dueAt: _dueAt,
            maxAttachmentSizeBytes:
                ((int.tryParse(_maxFileSizeController.text.trim()) ?? 2).clamp(
                          1,
                          5,
                        ) *
                        1024 *
                        1024)
                    .toInt(),
          );
          break;
        case _AdminContentKind.notification:
          await BackendService.createStudentNotification(
            schoolCode: widget.schoolCode,
            title: _titleController.text,
            message: _descriptionController.text,
            subject: _subjectController.text,
            targetClasses: _classesController.text,
          );
          break;
        case _AdminContentKind.discussion:
          await BackendService.createDiscussionRoom(
            schoolCode: widget.schoolCode,
            title: _titleController.text,
            description: _descriptionController.text,
            subject: _subjectController.text,
            targetClasses: _classesController.text,
          );
          break;
      }
      if (!mounted) return;
      _titleController.clear();
      _descriptionController.clear();
      _subjectController.clear();
      _classesController.clear();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$_heading berhasil disimpan.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Tidak dapat menyimpan: $error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAssignment = widget.kind == _AdminContentKind.assignment;
    final isNotification = widget.kind == _AdminContentKind.notification;
    final descriptionLabel = isNotification
        ? 'Isi notifikasi'
        : isAssignment
        ? 'Petunjuk / deskripsi tugas'
        : 'Deskripsi ruang diskusi';
    return Card(
      elevation: 0,
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _heading,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 5),
              const Text(
                'Konten tersimpan di Firestore dan tersedia realtime untuk kelas tujuan.',
                style: TextStyle(color: Colors.black54, fontSize: 12),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _titleController,
                decoration: InputDecoration(
                  labelText: isAssignment
                      ? 'Judul tugas'
                      : isNotification
                      ? 'Judul notifikasi'
                      : 'Nama ruang diskusi',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Judul wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _subjectController,
                decoration: const InputDecoration(labelText: 'Mata pelajaran'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Mata pelajaran wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _classesController,
                decoration: const InputDecoration(
                  labelText: 'Kelas tujuan',
                  hintText: 'Contoh: XII IPA 1, XII IPA 2',
                  helperText:
                      'Pisahkan kelas dengan koma; harus sama dengan kelas profil siswa.',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Kelas tujuan wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _descriptionController,
                minLines: 3,
                maxLines: 7,
                decoration: InputDecoration(
                  labelText: descriptionLabel,
                  alignLabelWithHint: true,
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Isi/deskripsi wajib diisi.'
                    : null,
              ),
              if (isAssignment) ...[
                const SizedBox(height: 10),
                TextFormField(
                  controller: _maxFileSizeController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Batas ukuran per file (MB)',
                    helperText: '1 sampai 5 MB. Maksimal 5 lampiran siswa.',
                  ),
                  validator: (value) {
                    final size = int.tryParse((value ?? '').trim());
                    return size == null || size < 1 || size > 5
                        ? 'Masukkan batas 1 sampai 5 MB.'
                        : null;
                  },
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _chooseDueDate,
                  icon: const Icon(Icons.event_outlined),
                  label: Text(
                    'Tenggat: ${_dueAt.day.toString().padLeft(2, '0')}/${_dueAt.month.toString().padLeft(2, '0')}/${_dueAt.year}',
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.publish_outlined),
                label: Text(_saving ? 'Menyimpan...' : 'Terbitkan'),
                style: FilledButton.styleFrom(backgroundColor: warnaUtama),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommunicationMessage extends StatelessWidget {
  const _CommunicationMessage(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Center(child: Text(message, textAlign: TextAlign.center)),
    );
  }
}
