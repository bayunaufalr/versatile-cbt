import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../services/backend_service.dart';

class StudentCommunicationPage extends StatelessWidget {
  const StudentCommunicationPage({
    super.key,
    required this.profile,
    this.initialTabIndex = 0,
  });

  final Map<String, dynamic> profile;
  final int initialTabIndex;

  String get _schoolCode => profile['school_code']?.toString() ?? '';
  String get _className => profile['class_name']?.toString() ?? '';

  @override
  Widget build(BuildContext context) {
    final selectedTab = initialTabIndex.clamp(0, 2).toInt();
    return DefaultTabController(
      length: 3,
      initialIndex: selectedTab,
      child: Scaffold(
        backgroundColor: warnaLatar,
        appBar: AppBar(
          title: const Text('Informasi & Komunikasi'),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(icon: Icon(Icons.assignment_outlined), text: 'Penugasan'),
              Tab(icon: Icon(Icons.notifications_outlined), text: 'Notifikasi'),
              Tab(icon: Icon(Icons.forum_outlined), text: 'Diskusi'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _AssignmentList(schoolCode: _schoolCode, className: _className),
            _NotificationList(schoolCode: _schoolCode, className: _className),
            _DiscussionRoomList(
              schoolCode: _schoolCode,
              className: _className,
              profile: profile,
            ),
          ],
        ),
      ),
    );
  }
}

class _AssignmentList extends StatelessWidget {
  const _AssignmentList({required this.schoolCode, required this.className});

  final String schoolCode;
  final String className;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: BackendService.watchStudentAssignments(
        schoolCode: schoolCode,
        className: className,
      ),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _LoadMessage(
            'Penugasan tidak dapat dimuat: ${snapshot.error}',
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return const _LoadMessage('Belum ada penugasan untuk kelas Anda.');
        }
        return ListView.separated(
          padding: const EdgeInsets.all(14),
          itemCount: docs.length,
          separatorBuilder: (_, index) => const SizedBox(height: 9),
          itemBuilder: (context, index) {
            final doc = docs[index];
            final data = doc.data();
            return Card(
              color: Colors.white,
              elevation: 0,
              child: ListTile(
                leading: const CircleAvatar(
                  child: Icon(Icons.assignment_outlined),
                ),
                title: Text(
                  data['title']?.toString() ?? 'Penugasan',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '${data['subject'] ?? 'Umum'} • ${data['createdByName'] ?? 'Guru'}\nTenggat: ${_formatDate(data['dueAt'])}',
                ),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.white,
                  builder: (_) =>
                      _AssignmentDetail(assignment: {'id': doc.id, ...data}),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _AssignmentDetail extends StatefulWidget {
  const _AssignmentDetail({required this.assignment});

  final Map<String, dynamic> assignment;

  @override
  State<_AssignmentDetail> createState() => _AssignmentDetailState();
}

class _AssignmentDetailState extends State<_AssignmentDetail> {
  final TextEditingController _answerController = TextEditingController();
  bool _saving = false;
  List<PlatformFile> _pickedAttachments = [];
  final Map<PlatformFile, int> _pickedAttachmentSizes = {};
  String? _loadedSubmissionId;

  @override
  void dispose() {
    _answerController.dispose();
    super.dispose();
  }

  Future<void> _pickAttachments() async {
    try {
      final selectedFiles = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png'],
      );
      if (!mounted || selectedFiles.isEmpty) {
        return;
      }

      final configuredMaxFiles =
          (widget.assignment['maxAttachments'] as num?)?.toInt() ?? 5;
      final maxFiles = configuredMaxFiles.clamp(1, 5);
      if (selectedFiles.length > maxFiles) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Maksimal $maxFiles lampiran untuk tugas ini.'),
          ),
        );
        return;
      }

      final configuredMaxBytes =
          (widget.assignment['maxAttachmentSizeBytes'] as num?)?.toInt() ??
          2 * 1024 * 1024;
      final maxBytes = configuredMaxBytes.clamp(1024 * 1024, 5 * 1024 * 1024);
      final selectedSizes = <PlatformFile, int>{};
      for (final file in selectedFiles) {
        final fileSize = file.lengthSync() ?? await file.length();
        if (!mounted) {
          return;
        }
        if (fileSize == null || fileSize <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Ukuran file ${file.name} tidak dapat dibaca.'),
            ),
          );
          return;
        }
        if (fileSize > maxBytes) {
          final maxMb = (maxBytes / (1024 * 1024)).toStringAsFixed(0);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${file.name} melebihi batas $maxMb MB per file.'),
            ),
          );
          return;
        }
        selectedSizes[file] = fileSize;
      }

      setState(() {
        _pickedAttachments = selectedFiles;
        _pickedAttachmentSizes
          ..clear()
          ..addAll(selectedSizes);
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File tidak dapat dipilih: $error')),
        );
      }
    }
  }

  Future<void> _submit() async {
    if (_saving) {
      return;
    }
    setState(() => _saving = true);
    try {
      await BackendService.submitAssignment(
        assignment: widget.assignment,
        answerText: _answerController.text,
        attachments: _pickedAttachments,
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Jawaban tugas berhasil dikirim.')),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Gagal mengirim tugas: $error')));
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final assignmentId = widget.assignment['id'].toString();
    final dueAt = widget.assignment['dueAt'];
    final isPastDue =
        dueAt is Timestamp && DateTime.now().isAfter(dueAt.toDate());
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          18,
          18,
          18 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.assignment['title']?.toString() ?? 'Penugasan',
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '${widget.assignment['subject'] ?? 'Umum'} • ${widget.assignment['createdByName'] ?? 'Guru'}',
                style: const TextStyle(color: Colors.black54),
              ),
              const SizedBox(height: 14),
              Text(widget.assignment['description']?.toString() ?? '-'),
              const SizedBox(height: 12),
              Text('Tenggat: ${_formatDate(dueAt)}'),
              const SizedBox(height: 18),
              StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: BackendService.watchMyAssignmentSubmission(
                  assignmentId,
                ),
                builder: (context, snapshot) {
                  final submission = snapshot.data?.data();
                  if (submission != null &&
                      _loadedSubmissionId != snapshot.data!.id) {
                    _loadedSubmissionId = snapshot.data!.id;
                    _answerController.text =
                        submission['answerText']?.toString() ?? '';
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (submission != null)
                        Text(
                          'Status: ${submission['status'] == 'graded' ? 'Sudah dinilai' : 'Sudah dikirim'}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      if (submission?['grade'] != null)
                        Text('Nilai: ${submission!['grade']}'),
                      if (submission?['feedback'] != null)
                        Text('Catatan guru: ${submission!['feedback']}'),
                      if ((submission?['attachments'] as List? ?? const [])
                          .isNotEmpty) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Lampiran terkirim',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        ...((submission!['attachments'] as List)
                            .whereType<Map>()
                            .map(
                              (item) => ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.attach_file),
                                title: Text(
                                  item['name']?.toString() ?? 'Lampiran',
                                ),
                                subtitle: Text(
                                  '${(((item['sizeBytes'] as num?)?.toInt() ?? 0) / (1024 * 1024)).toStringAsFixed(2)} MB',
                                ),
                              ),
                            )),
                      ],
                      const SizedBox(height: 8),
                      TextField(
                        controller: _answerController,
                        minLines: 4,
                        maxLines: 8,
                        enabled: !isPastDue,
                        decoration: const InputDecoration(
                          labelText: 'Jawaban / isi tugas',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: isPastDue || _saving
                              ? null
                              : _pickAttachments,
                          icon: const Icon(Icons.attach_file),
                          label: Text(
                            'Lampirkan file (${_pickedAttachments.length}/${(widget.assignment['maxAttachments'] as num?)?.toInt() ?? 5})',
                          ),
                        ),
                      ),
                      if (_pickedAttachments.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        ..._pickedAttachments.map(
                          (file) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(
                              Icons.insert_drive_file_outlined,
                            ),
                            title: Text(
                              file.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${((_pickedAttachmentSizes[file] ?? 0) / (1024 * 1024)).toStringAsFixed(2)} MB',
                            ),
                            trailing: IconButton(
                              tooltip: 'Hapus lampiran',
                              onPressed: _saving
                                  ? null
                                  : () => setState(() {
                                      _pickedAttachments.remove(file);
                                      _pickedAttachmentSizes.remove(file);
                                    }),
                              icon: const Icon(Icons.close),
                            ),
                          ),
                        ),
                      ],
                      Text(
                        'Format: PDF, DOC, DOCX, JPG, JPEG, PNG. Batas per file: ${(((widget.assignment['maxAttachmentSizeBytes'] as num?)?.toInt() ?? 2 * 1024 * 1024) / (1024 * 1024)).toStringAsFixed(1)} MB. Maksimal ${(widget.assignment['maxAttachments'] as num?)?.toInt() ?? 5} file.',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: isPastDue || _saving ? null : _submit,
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.send_outlined),
                        label: Text(
                          isPastDue ? 'Tenggat berakhir' : 'Kirim jawaban',
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotificationList extends StatelessWidget {
  const _NotificationList({required this.schoolCode, required this.className});

  final String schoolCode;
  final String className;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: BackendService.watchStudentNotifications(
        schoolCode: schoolCode,
        className: className,
      ),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _LoadMessage(
            'Notifikasi tidak dapat dimuat: ${snapshot.error}',
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return const _LoadMessage('Belum ada notifikasi baru.');
        }
        return ListView.separated(
          padding: const EdgeInsets.all(14),
          itemCount: docs.length,
          separatorBuilder: (_, index) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final data = docs[index].data();
            return Card(
              color: Colors.white,
              elevation: 0,
              child: ListTile(
                leading: const Icon(
                  Icons.notifications_active_outlined,
                  color: warnaUtama,
                ),
                title: Text(data['title']?.toString() ?? 'Informasi'),
                subtitle: Text(
                  '${data['message'] ?? ''}\n${data['createdByName'] ?? 'Guru/Admin'} • ${_formatDate(data['createdAt'])}',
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

class _DiscussionRoomList extends StatelessWidget {
  const _DiscussionRoomList({
    required this.schoolCode,
    required this.className,
    required this.profile,
  });

  final String schoolCode;
  final String className;
  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: BackendService.watchStudentDiscussionRooms(
        schoolCode: schoolCode,
        className: className,
      ),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _LoadMessage(
            'Ruang diskusi tidak dapat dimuat: ${snapshot.error}',
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return const _LoadMessage(
            'Belum ada ruang diskusi untuk kelas Anda.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(14),
          itemCount: docs.length,
          separatorBuilder: (_, index) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final doc = docs[index];
            final data = doc.data();
            return Card(
              color: Colors.white,
              elevation: 0,
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.forum_outlined)),
                title: Text(data['title']?.toString() ?? 'Ruang diskusi'),
                subtitle: Text(
                  '${data['subject'] ?? 'Umum'} • ${data['createdByName'] ?? 'Guru'}\n${data['description'] ?? ''}',
                ),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => _DiscussionRoomPage(
                      roomId: doc.id,
                      room: data,
                      profile: profile,
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _DiscussionRoomPage extends StatefulWidget {
  const _DiscussionRoomPage({
    required this.roomId,
    required this.room,
    required this.profile,
  });

  final String roomId;
  final Map<String, dynamic> room;
  final Map<String, dynamic> profile;

  @override
  State<_DiscussionRoomPage> createState() => _DiscussionRoomPageState();
}

class _DiscussionRoomPageState extends State<_DiscussionRoomPage> {
  final TextEditingController _messageController = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || _messageController.text.trim().isEmpty) {
      return;
    }
    setState(() => _sending = true);
    try {
      await BackendService.sendDiscussionMessage(
        roomId: widget.roomId,
        message: _messageController.text,
      );
      if (!mounted) {
        return;
      }
      _messageController.clear();
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Pesan gagal dikirim: $error')));
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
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
                  return _LoadMessage(
                    'Pesan tidak dapat dimuat: ${snapshot.error}',
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snapshot.data!.docs;
                if (docs.isEmpty) {
                  return const _LoadMessage(
                    'Belum ada pesan. Mulai diskusi dengan mengirim pesan pertama.',
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: docs.length,
                  itemBuilder: (context, index) {
                    final data = docs[index].data();
                    final mine = data['authorId'] == widget.profile['user_id'];
                    return Align(
                      alignment: mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 320),
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: mine ? const Color(0xFFE5EEFF) : Colors.white,
                          borderRadius: BorderRadius.circular(13),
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
                            const SizedBox(height: 3),
                            Text(
                              _formatDate(data['createdAt']),
                              style: const TextStyle(
                                fontSize: 9,
                                color: Colors.black45,
                              ),
                            ),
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
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: 'Tulis pesan diskusi...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 17,
                            height: 17,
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

class _LoadMessage extends StatelessWidget {
  const _LoadMessage(this.message);
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(message, textAlign: TextAlign.center),
      ),
    );
  }
}

String _formatDate(dynamic value) {
  DateTime? date;
  if (value is Timestamp) {
    date = value.toDate();
  }
  if (value is DateTime) {
    date = value;
  }
  if (date == null) {
    return 'Belum ditentukan';
  }
  final local = date.toLocal();
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$day/$month/${local.year} $hour:$minute';
}
