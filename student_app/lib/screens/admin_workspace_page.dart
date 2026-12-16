import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../services/backend_service.dart';
import 'admin_communication_panel.dart';

class AdminWorkspacePage extends StatelessWidget {
  const AdminWorkspacePage({super.key, required this.profile});

  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    final role = profile['role']?.toString() ?? '';
    final canCreateStudents =
        role == 'super_admin' || role == 'admin' || role == 'platform_admin';
    final isPlatformAdmin = role == 'platform_admin';
    final tabs = <Tab>[
      const Tab(icon: Icon(Icons.upload_file_outlined), text: 'Buat / upload'),
      const Tab(icon: Icon(Icons.edit_note_outlined), text: 'Edit soal'),
      const Tab(icon: Icon(Icons.grading_outlined), text: 'Penilaian'),
      const Tab(icon: Icon(Icons.forum_outlined), text: 'Komunikasi'),
      if (canCreateStudents)
        const Tab(
          icon: Icon(Icons.person_add_alt_1_outlined),
          text: 'Akun siswa',
        ),
      if (isPlatformAdmin)
        const Tab(
          icon: Icon(Icons.apartment_outlined),
          text: 'Sekolah & akun global',
        ),
    ];
    final pages = <Widget>[
      _CreateExamPanel(profile: profile),
      _EditExamPanel(profile: profile),
      _GradePanel(profile: profile),
      AdminCommunicationPanel(profile: profile),
      if (canCreateStudents) _StudentAccountPanel(profile: profile),
      if (isPlatformAdmin) _PlatformAdministrationPanel(profile: profile),
    ];

    return DefaultTabController(
      length: tabs.length,
      child: Column(
        children: [
          Material(
            color: Colors.white,
            child: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: tabs,
            ),
          ),
          Expanded(child: TabBarView(children: pages)),
        ],
      ),
    );
  }
}

class _PlatformAdministrationPanel extends StatefulWidget {
  const _PlatformAdministrationPanel({required this.profile});
  final Map<String, dynamic> profile;

  @override
  State<_PlatformAdministrationPanel> createState() =>
      _PlatformAdministrationPanelState();
}

class _PlatformAdministrationPanelState
    extends State<_PlatformAdministrationPanel> {
  final _schoolCode = TextEditingController();
  final _schoolName = TextEditingController();
  final _accountName = TextEditingController();
  final _accountEmail = TextEditingController();
  final _accountPassword = TextEditingController();
  final _username = TextEditingController();
  final _studentNumber = TextEditingController();
  final _className = TextEditingController();
  final _subjects = TextEditingController();
  String _role = 'admin';
  String? _selectedSchool;
  bool _saving = false;

  @override
  void dispose() {
    _schoolCode.dispose();
    _schoolName.dispose();
    _accountName.dispose();
    _accountEmail.dispose();
    _accountPassword.dispose();
    _username.dispose();
    _studentNumber.dispose();
    _className.dispose();
    _subjects.dispose();
    super.dispose();
  }

  Future<void> _createSchool() async {
    setState(() => _saving = true);
    try {
      await BackendService.createSchool(
        schoolCode: _schoolCode.text,
        schoolName: _schoolName.text,
      );
      if (!mounted) return;
      _schoolCode.clear();
      _schoolName.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sekolah baru berhasil dibuat.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Sekolah gagal dibuat: $error')));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _createAccount() async {
    final schoolCode = _selectedSchool;
    if (schoolCode == null || schoolCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih sekolah tujuan terlebih dahulu.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await BackendService.createSchoolAccount(
        schoolCode: schoolCode,
        role: _role,
        fullName: _accountName.text,
        email: _accountEmail.text,
        password: _accountPassword.text,
        username: _username.text,
        studentNumber: _studentNumber.text,
        className: _className.text,
        subjects: _subjects.text
            .split(',')
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toList(),
      );
      if (!mounted) return;
      _accountName.clear();
      _accountEmail.clear();
      _accountPassword.clear();
      _username.clear();
      _studentNumber.clear();
      _className.clear();
      _subjects.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Akun berhasil dibuat dan dimasukkan ke sekolah.'),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Akun gagal dibuat: $error')));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: Colors.white,
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Buat sekolah baru',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _schoolCode,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'ID / kode sekolah',
                    hintText: 'Contoh: SMA001',
                  ),
                ),
                const SizedBox(height: 9),
                TextField(
                  controller: _schoolName,
                  decoration: const InputDecoration(labelText: 'Nama sekolah'),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _saving ? null : _createSchool,
                  icon: const Icon(Icons.add_business),
                  label: const Text('Buat sekolah'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: Colors.white,
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('schools')
                  .orderBy('schoolName')
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Text('Sekolah tidak dapat dimuat: ${snapshot.error}');
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snapshot.data!.docs;
                final codes = docs.map((doc) => doc.id).toList();
                if (codes.isNotEmpty &&
                    (_selectedSchool == null ||
                        !codes.contains(_selectedSchool))) {
                  _selectedSchool = codes.first;
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Buat akun untuk sekolah',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: _selectedSchool,
                      decoration: const InputDecoration(
                        labelText: 'Sekolah tujuan',
                      ),
                      items: docs
                          .map(
                            (doc) => DropdownMenuItem(
                              value: doc.id,
                              child: Text(
                                '${doc.id} • ${doc.data()['schoolName'] ?? 'Sekolah'}',
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) =>
                          setState(() => _selectedSchool = value),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: _role,
                      decoration: const InputDecoration(
                        labelText: 'Jenis akun',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'admin',
                          child: Text('Administrator sekolah'),
                        ),
                        DropdownMenuItem(value: 'teacher', child: Text('Guru')),
                        DropdownMenuItem(
                          value: 'student',
                          child: Text('Siswa'),
                        ),
                      ],
                      onChanged: (value) =>
                          setState(() => _role = value ?? 'admin'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _accountName,
                      decoration: const InputDecoration(
                        labelText: 'Nama lengkap',
                      ),
                    ),
                    const SizedBox(height: 9),
                    TextField(
                      controller: _accountEmail,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(labelText: 'Email'),
                    ),
                    const SizedBox(height: 9),
                    TextField(
                      controller: _accountPassword,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Password awal (minimal 8 karakter)',
                      ),
                    ),
                    if (_role == 'teacher') ...[
                      const SizedBox(height: 9),
                      TextField(
                        controller: _subjects,
                        decoration: const InputDecoration(
                          labelText: 'Mata pelajaran (pisahkan koma)',
                        ),
                      ),
                    ],
                    if (_role == 'student') ...[
                      const SizedBox(height: 9),
                      TextField(
                        controller: _username,
                        decoration: const InputDecoration(
                          labelText: 'Username / nomor peserta',
                        ),
                      ),
                      const SizedBox(height: 9),
                      TextField(
                        controller: _studentNumber,
                        decoration: const InputDecoration(
                          labelText: 'NIS / nomor siswa',
                        ),
                      ),
                      const SizedBox(height: 9),
                      TextField(
                        controller: _className,
                        decoration: const InputDecoration(labelText: 'Kelas'),
                      ),
                    ],
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _saving || docs.isEmpty
                          ? null
                          : _createAccount,
                      icon: const Icon(Icons.person_add_alt_1),
                      label: const Text('Buat akun di sekolah terpilih'),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Administrator Utama dapat memilih sekolah mana pun. Untuk masuk ke sekolah lain pada APK, gunakan kode sekolah tersebut pada layar login.',
                      style: TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: Colors.white,
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('schools')
                  .orderBy('schoolName')
                  .snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const SizedBox.shrink();
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Daftar seluruh sekolah',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    ...snapshot.data!.docs.map(
                      (doc) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          doc.data()['schoolName']?.toString() ?? 'Sekolah',
                        ),
                        subtitle: Text(
                          'ID: ${doc.id} • ${doc.data()['isActive'] == false ? 'Nonaktif' : 'Aktif'}',
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _StudentAccountPanel extends StatefulWidget {
  const _StudentAccountPanel({required this.profile});

  final Map<String, dynamic> profile;

  @override
  State<_StudentAccountPanel> createState() => _StudentAccountPanelState();
}

class _StudentAccountPanelState extends State<_StudentAccountPanel> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _studentNumberController = TextEditingController();
  final _classController = TextEditingController();
  bool _busy = false;
  bool _obscurePassword = true;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _studentNumberController.dispose();
    _classController.dispose();
    super.dispose();
  }

  Future<void> _createStudent() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await BackendService.createStudentAccount(
        fullName: _nameController.text,
        email: _emailController.text,
        password: _passwordController.text,
        studentNumber: _studentNumberController.text,
        className: _classController.text,
      );
      if (!mounted) return;
      _formKey.currentState!.reset();
      _nameController.clear();
      _emailController.clear();
      _passwordController.clear();
      _studentNumberController.clear();
      _classController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Akun siswa berhasil dibuat.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membuat akun siswa: $error')),
      );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Card(
            elevation: 0,
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFFE0E7EF)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Tambah akun siswa',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Akun dibuat pada Firebase Authentication dan profil siswa disimpan pada sekolah ${widget.profile['school_code'] ?? '-'}.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _nameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Nama lengkap',
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Nama lengkap wajib diisi.'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Alamat e-mail',
                      ),
                      validator: (value) =>
                          value == null ||
                              !RegExp(
                                r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
                              ).hasMatch(value.trim())
                          ? 'Masukkan alamat e-mail yang valid.'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _studentNumberController,
                      decoration: const InputDecoration(
                        labelText: 'NIS / nomor peserta',
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Nomor peserta wajib diisi.'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _classController,
                      decoration: const InputDecoration(labelText: 'Kelas'),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Kelas wajib diisi.'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(
                        labelText: 'Password awal (minimal 8 karakter)',
                        suffixIcon: IconButton(
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                      validator: (value) => value == null || value.length < 8
                          ? 'Password minimal 8 karakter.'
                          : null,
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: _busy ? null : _createStudent,
                      icon: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.person_add_alt_1),
                      label: Text(
                        _busy ? 'Membuat akun...' : 'Buat akun siswa',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CreateExamPanel extends StatefulWidget {
  const _CreateExamPanel({required this.profile});
  final Map<String, dynamic> profile;

  @override
  State<_CreateExamPanel> createState() => _CreateExamPanelState();
}

class _CreateExamPanelState extends State<_CreateExamPanel> {
  final _title = TextEditingController();
  final _subject = TextEditingController();
  final _className = TextEditingController();
  final _instructions = TextEditingController(
    text: 'Kerjakan semua soal dengan teliti.',
  );
  final _duration = TextEditingController(text: '120');
  final _minimum = TextEditingController(text: '70');
  final _questionsJson = TextEditingController();
  bool _showScore = false;
  bool _showSummary = false;
  bool _showKey = false;
  bool _useIrt = false;
  bool _publish = false;
  bool _busy = false;
  DateTime _startsAt = DateTime.now();
  DateTime _endsAt = DateTime.now().add(const Duration(hours: 3));

  @override
  void dispose() {
    _title.dispose();
    _subject.dispose();
    _className.dispose();
    _instructions.dispose();
    _duration.dispose();
    _minimum.dispose();
    _questionsJson.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime({required bool start}) async {
    final current = start ? _startsAt : _endsAt;
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (!mounted || time == null) return;
    final selected = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    setState(() {
      if (start) {
        _startsAt = selected;
        if (!_endsAt.isAfter(_startsAt)) {
          _endsAt = _startsAt.add(const Duration(hours: 3));
        }
      } else {
        _endsAt = selected;
      }
    });
  }

  Future<void> _pickQuestionJson() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final source = utf8.decode(bytes);
      final decoded = jsonDecode(source);
      if (decoded is! Map || decoded['questions'] is! List) {
        throw const FormatException(
          'JSON harus berupa object yang berisi array questions.',
        );
      }
      if (!mounted) return;
      setState(() {
        _questionsJson.text = source;
        if (_title.text.trim().isEmpty && decoded['title'] != null) {
          _title.text = decoded['title'].toString();
        }
        if (_subject.text.trim().isEmpty && decoded['subject'] != null) {
          _subject.text = decoded['subject'].toString();
        }
        if (_className.text.trim().isEmpty && decoded['className'] != null) {
          _className.text = decoded['className'].toString();
        }
      });
      _message(
        'File ${file.name} berhasil dibaca. Periksa isinya sebelum menyimpan.',
      );
    } catch (error) {
      if (mounted) {
        _message('File JSON gagal dibaca: $error');
      }
    }
  }

  Future<void> _saveExam() async {
    if (_busy) return;
    final title = _title.text.trim();
    final subject = _subject.text.trim();
    final raw = _questionsJson.text.trim();
    final duration = int.tryParse(_duration.text.trim());
    final minimum = int.tryParse(_minimum.text.trim());
    if (title.isEmpty ||
        subject.isEmpty ||
        raw.isEmpty ||
        duration == null ||
        duration < 1) {
      _message('Judul, mapel, durasi, dan JSON soal wajib diisi.');
      return;
    }
    if (minimum == null || minimum < 0 || minimum > duration) {
      _message('Waktu minimal harus berada antara 0 dan durasi ujian.');
      return;
    }
    if (!_endsAt.isAfter(_startsAt)) {
      _message('Waktu berakhir harus sesudah waktu mulai.');
      return;
    }

    try {
      final parsed = jsonDecode(raw);
      if (parsed is! Map || parsed['questions'] is! List) {
        throw const FormatException(
          'JSON harus berupa object dengan properti questions berupa array.',
        );
      }
      final questions = _normalizeQuestions(
        List<Map<String, dynamic>>.from(
          (parsed['questions'] as List).map(
            (item) => Map<String, dynamic>.from(item as Map),
          ),
        ),
      );
      if (questions.isEmpty) {
        throw const FormatException('Minimal satu soal harus dimasukkan.');
      }
      if (questions.length > 240) {
        throw const FormatException(
          'Maksimal 240 soal per sekali simpan dari APK agar tidak melewati batas batch Firestore.',
        );
      }
      if (_useIrt) _validateIrt(questions);

      setState(() => _busy = true);
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('Sesi login sudah berakhir.');
      final schoolCode = widget.profile['school_code']?.toString();
      if (schoolCode == null || schoolCode.isEmpty) {
        throw StateError('Kode sekolah tidak ditemukan pada profil.');
      }
      if (widget.profile['role'] == 'teacher') {
        final subjects = List<String>.from(
          widget.profile['subjects'] ?? const [],
        );
        if (!subjects
            .map((value) => value.toLowerCase())
            .contains(subject.toLowerCase())) {
          throw StateError(
            'Guru hanya dapat membuat ujian untuk mata pelajaran yang diampu.',
          );
        }
      }

      final examRef = FirebaseFirestore.instance.collection('exams').doc();
      // Parent ujian dibuat lebih dahulu agar aturan Firestore dapat membaca
      // dokumen induk saat batch subkoleksi questions/answerKeys divalidasi.
      await examRef.set({
        'schoolCode': schoolCode,
        'createdBy': user.uid,
        'createdByName':
            widget.profile['full_name'] ?? user.email ?? 'Guru/Admin',
        'createdByEmail': user.email ?? '',
        'title': title,
        'subject': subject,
        'className': _className.text.trim().isEmpty
            ? null
            : _className.text.trim(),
        'instructions': _instructions.text.trim(),
        'durationMinutes': duration,
        'minimumDurationMinutes': minimum,
        'questionCount': questions.length,
        'startsAt': Timestamp.fromDate(_startsAt),
        'endsAt': Timestamp.fromDate(_endsAt),
        'requiresPassword': false,
        'passwordProof': null,
        'allowRetake': false,
        'maxAttempts': 1,
        'showScore': _showScore,
        'showAnswerSummary': _showSummary,
        'showAnswerKey': _showKey && _showSummary,
        'requireKiosk': false,
        'useIRT': _useIrt,
        'irtModel': _useIrt ? 'rasch_1pl' : null,
        'isPublished': _publish,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      try {
        final batch = FirebaseFirestore.instance.batch();
        for (final item in questions) {
          final qid = item['id'] as String;
          final questionRef = examRef.collection('questions').doc(qid);
          final answerRef = examRef.collection('answerKeys').doc(qid);
          final questionData = Map<String, dynamic>.from(
            item['question'] as Map,
          );
          final keyData = Map<String, dynamic>.from(item['key'] as Map);
          batch.set(questionRef, questionData);
          batch.set(answerRef, keyData);
        }
        await batch.commit();
      } catch (_) {
        // Jangan tinggalkan ujian kosong jika penyimpanan bank soal gagal.
        await examRef.delete();
        rethrow;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _title.clear();
        _questionsJson.clear();
      });
      _message('Ujian berhasil dibuat. ID: ${examRef.id}');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _message('Gagal menyimpan ujian: $error');
    }
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        const Text(
          'Buat ujian dari JSON',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        const Text(
          'Tempelkan JSON berisi semua jenis soal. Kunci jawaban disimpan terpisah dari soal yang dibaca siswa.',
          style: TextStyle(color: Colors.black54, fontSize: 12, height: 1.45),
        ),
        const SizedBox(height: 12),
        _field(_title, 'Judul ujian'),
        _field(_subject, 'Mata pelajaran'),
        _field(_className, 'Kelas sasaran (kosong = semua kelas)'),
        _field(_instructions, 'Petunjuk ujian', maxLines: 2),
        Row(
          children: [
            Expanded(child: _field(_duration, 'Durasi (menit)', number: true)),
            const SizedBox(width: 10),
            Expanded(child: _field(_minimum, 'Minimal (menit)', number: true)),
          ],
        ),
        Card(
          elevation: 0,
          color: const Color(0xFFF4F7FB),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _dateButton(
                  'Mulai',
                  _startsAt,
                  () => _pickDateTime(start: true),
                ),
                const SizedBox(height: 8),
                _dateButton(
                  'Berakhir',
                  _endsAt,
                  () => _pickDateTime(start: false),
                ),
              ],
            ),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'Tampilkan nilai setelah penilaian selesai',
            style: TextStyle(fontSize: 12),
          ),
          value: _showScore,
          onChanged: (value) => setState(() => _showScore = value ?? false),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'Tampilkan ringkasan jawaban siswa',
            style: TextStyle(fontSize: 12),
          ),
          value: _showSummary,
          onChanged: (value) => setState(() => _showSummary = value ?? false),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'Izinkan siswa melihat kunci dan pembahasan',
            style: TextStyle(fontSize: 12),
          ),
          value: _showKey,
          onChanged: (value) => setState(() => _showKey = value ?? false),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'Gunakan IRT Rasch 1PL',
            style: TextStyle(fontSize: 12),
          ),
          subtitle: const Text(
            'Hanya soal objektif semua-benar. Setiap soal wajib memiliki difficulty Rasch hasil kalibrasi; tidak bisa digabung isian/essay atau skor parsial.',
            style: TextStyle(fontSize: 10),
          ),
          value: _useIrt,
          onChanged: (value) => setState(() => _useIrt = value ?? false),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'Publikasikan setelah disimpan',
            style: TextStyle(fontSize: 12),
          ),
          value: _publish,
          onChanged: (value) => setState(() => _publish = value ?? false),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _busy ? null : _pickQuestionJson,
          icon: const Icon(Icons.folder_open_outlined),
          label: const Text('Pilih file JSON dari perangkat'),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _questionsJson,
          minLines: 12,
          maxLines: 24,
          decoration: const InputDecoration(
            labelText: 'JSON soal dan kunci',
            alignLabelWithHint: true,
            border: OutlineInputBorder(),
            hintText:
                '{"questions":[{"type":"single_choice","prompt":"...","options":{"A":"...","B":"..."},"correct_answer":"A"}]}',
          ),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 48,
          child: FilledButton.icon(
            onPressed: _busy ? null : _saveExam,
            icon: _busy
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.cloud_upload_outlined),
            label: Text(_busy ? 'Menyimpan...' : 'Simpan ujian'),
            style: FilledButton.styleFrom(
              backgroundColor: warnaUtama,
              foregroundColor: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Jenis: single_choice, multiple_choice, true_false, matching, short_answer, essay. Contoh format JSON lengkap tersedia pada folder docs.',
          style: TextStyle(color: Colors.black54, fontSize: 10, height: 1.4),
        ),
      ],
    );
  }

  Widget _dateButton(String label, DateTime value, VoidCallback onTap) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '$label: ${_dateText(value)}',
            style: const TextStyle(fontSize: 11),
          ),
        ),
        TextButton(onPressed: onTap, child: const Text('Ubah waktu')),
      ],
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int maxLines = 1,
    bool number = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        keyboardType: number ? TextInputType.number : TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}

class _EditExamPanel extends StatelessWidget {
  const _EditExamPanel({required this.profile});
  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    if (profile['role'] == 'teacher' &&
        (profile['subjects'] is! List ||
            (profile['subjects'] as List).isEmpty)) {
      return _emptyMessage(
        'Akun guru belum memiliki mapel. Hubungi Administrator.',
      );
    }
    final schoolCode = profile['school_code']?.toString() ?? '';
    Query<Map<String, dynamic>> query = FirebaseFirestore.instance
        .collection('exams')
        .where('schoolCode', isEqualTo: schoolCode);
    if (profile['role'] == 'teacher') {
      final subjects = List<String>.from(profile['subjects'] ?? const []);
      if (subjects.isNotEmpty) {
        query = query.where('subject', whereIn: subjects.take(30).toList());
      }
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _emptyMessage('Gagal membaca ujian: ${snapshot.error}');
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs.toList()
          ..sort(
            (a, b) => (a.data()['title'] ?? '').toString().compareTo(
              (b.data()['title'] ?? '').toString(),
            ),
          );
        if (docs.isEmpty) {
          return _emptyMessage('Belum ada ujian yang dapat dikelola.');
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: docs.map((doc) {
            final data = doc.data();
            return Card(
              elevation: 0,
              child: ListTile(
                title: Text(data['title']?.toString() ?? 'Ujian'),
                subtitle: Text(
                  '${data['subject'] ?? '-'} • ${data['questionCount'] ?? 0} soal • ${data['isPublished'] == true ? 'Terbit' : 'Draft'}',
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _editQuestions(context, doc.id, data),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  Future<void> _editQuestions(
    BuildContext context,
    String examId,
    Map<String, dynamic> exam,
  ) async {
    final ref = FirebaseFirestore.instance.collection('exams').doc(examId);
    try {
      final questionDocs = await ref
          .collection('questions')
          .orderBy('ordinal')
          .get();
      final keyDocs = await ref.collection('answerKeys').get();
      final keys = {for (final doc in keyDocs.docs) doc.id: doc.data()};
      final initial = questionDocs.docs.map((doc) {
        final q = doc.data();
        final key = keys[doc.id] ?? <String, dynamic>{};
        return <String, dynamic>{
          'id': doc.id,
          'type': q['questionType'] ?? 'single_choice',
          'prompt': q['prompt'] ?? '',
          'topic': q['topic'] ?? '',
          'points': q['points'] ?? 1,
          if (q['difficulty'] is num) 'difficulty': q['difficulty'],
          'grading_mode': q['gradingMode'] ?? 'partial',
          if (q['options'] != null) 'options': q['options'],
          if (q['statements'] != null) 'statements': q['statements'],
          if (q['leftItems'] != null) 'left_items': q['leftItems'],
          if (q['rightItems'] != null) 'right_items': q['rightItems'],
          if (q['imageData'] != null) 'imageData': q['imageData'],
          if (q['imageUrl'] != null) 'imageUrl': q['imageUrl'],
          if (key['correctOption'] != null)
            'correct_answer': key['correctOption'],
          if (key['correctOptions'] != null)
            'correct_options': key['correctOptions'],
          if (key['correctAnswers'] != null)
            'correct_answers': key['correctAnswers'],
          if (key['correctPairs'] != null) 'correct_pairs': key['correctPairs'],
          if (key['explanation'] != null) 'explanation': key['explanation'],
        };
      }).toList();
      final controller = TextEditingController(
        text: const JsonEncoder.withIndent(
          '  ',
        ).convert({'questions': initial}),
      );
      if (!context.mounted) {
        controller.dispose();
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Edit soal: ${exam['title'] ?? ''}'),
          content: SizedBox(
            width: 720,
            child: SingleChildScrollView(
              child: TextField(
                controller: controller,
                minLines: 16,
                maxLines: 24,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  helperText:
                      'Edit seluruh array questions. Jenis dan kunci soal dipertahankan dalam JSON.',
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('BATAL'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('SIMPAN'),
            ),
          ],
        ),
      );
      if (confirmed == true) {
        final decoded = jsonDecode(controller.text);
        if (decoded is! Map || decoded['questions'] is! List) {
          throw const FormatException('JSON harus memiliki array questions.');
        }
        final rawQuestions = List<Map<String, dynamic>>.from(
          (decoded['questions'] as List).map(
            (item) => Map<String, dynamic>.from(item as Map),
          ),
        );
        final normalized = _normalizeQuestions(rawQuestions);
        if (exam['useIRT'] == true) _validateIrt(normalized);
        if (normalized.isEmpty) {
          throw const FormatException(
            'Ujian harus memiliki minimal satu soal.',
          );
        }
        if (normalized.length > 240) {
          throw const FormatException(
            'Maksimal 240 soal per penyimpanan melalui APK.',
          );
        }

        final keep = <String>{};
        var batch = FirebaseFirestore.instance.batch();
        var operationCount = 0;

        Future<void> commitBatchIfNeeded() async {
          if (operationCount >= 450) {
            await batch.commit();
            batch = FirebaseFirestore.instance.batch();
            operationCount = 0;
          }
        }

        for (final item in normalized) {
          final id = item['id'] as String;
          keep.add(id);
          batch.set(
            ref.collection('questions').doc(id),
            Map<String, dynamic>.from(item['question'] as Map),
          );
          batch.set(
            ref.collection('answerKeys').doc(id),
            Map<String, dynamic>.from(item['key'] as Map),
          );
          operationCount += 2;
          await commitBatchIfNeeded();
        }
        for (final doc in questionDocs.docs) {
          if (!keep.contains(doc.id)) {
            batch.delete(doc.reference);
            batch.delete(ref.collection('answerKeys').doc(doc.id));
            operationCount += 2;
            await commitBatchIfNeeded();
          }
        }
        if (operationCount > 0) {
          await batch.commit();
        }
        await ref.update({
          'questionCount': normalized.length,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Soal berhasil diperbarui.')),
          );
        }
      }
      controller.dispose();
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Gagal mengedit soal: $error')));
      }
    }
  }
}

class _GradePanel extends StatelessWidget {
  const _GradePanel({required this.profile});
  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    if (profile['role'] == 'teacher' &&
        (profile['subjects'] is! List ||
            (profile['subjects'] as List).isEmpty)) {
      return _emptyMessage(
        'Akun guru belum memiliki mapel. Hubungi Administrator.',
      );
    }
    final schoolCode = profile['school_code']?.toString() ?? '';
    Query<Map<String, dynamic>> query = FirebaseFirestore.instance
        .collection('attempts')
        .where('schoolCode', isEqualTo: schoolCode);
    if (profile['role'] == 'teacher') {
      final permitted = List<String>.from(profile['subjects'] ?? const []);
      if (permitted.isNotEmpty) {
        query = query.where('subject', whereIn: permitted.take(30).toList());
      }
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _emptyMessage('Gagal membaca hasil ujian: ${snapshot.error}');
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final allowed = profile['role'] == 'teacher'
            ? List<String>.from(
                profile['subjects'] ?? const [],
              ).map((s) => s.toLowerCase()).toSet()
            : <String>{};
        final docs =
            snapshot.data!.docs.where((doc) {
              final data = doc.data();
              if (!{'submitted', 'force_ended'}.contains(data['status'])) {
                return false;
              }
              if (profile['role'] == 'teacher' &&
                  !allowed.contains(
                    (data['subject'] ?? '').toString().toLowerCase(),
                  )) {
                return false;
              }
              return true;
            }).toList()..sort(
              (a, b) =>
                  _asDate(
                    b.data()['submittedAt'] ??
                        b.data()['endedAt'] ??
                        b.data()['startedAt'],
                  ).compareTo(
                    _asDate(
                      a.data()['submittedAt'] ??
                          a.data()['endedAt'] ??
                          a.data()['startedAt'],
                    ),
                  ),
            );
        if (docs.isEmpty) {
          return _emptyMessage('Belum ada hasil yang perlu dinilai.');
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: docs.map((doc) {
            final data = doc.data();
            return Card(
              elevation: 0,
              child: ListTile(
                title: Text(data['studentName']?.toString() ?? 'Siswa'),
                subtitle: Text(
                  '${data['examTitle'] ?? '-'}\n${data['subject'] ?? '-'} • ${data['className'] ?? '-'}',
                ),
                isThreeLine: true,
                trailing: const Icon(Icons.rate_review_outlined),
                onTap: () => _gradeAttempt(context, doc.id, data),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  Future<void> _gradeAttempt(
    BuildContext context,
    String attemptId,
    Map<String, dynamic> attempt,
  ) async {
    final db = FirebaseFirestore.instance;
    final examRef = db.collection('exams').doc(attempt['examId'].toString());
    try {
      final qDocs = await examRef
          .collection('questions')
          .orderBy('ordinal')
          .get();
      final keyDocs = await examRef.collection('answerKeys').get();
      final previousSnapshot = await db
          .collection('attemptResults')
          .doc(attemptId)
          .get();
      final previous = previousSnapshot.data() ?? <String, dynamic>{};
      final manualGrades = Map<String, dynamic>.from(
        previous['manualGrades'] ?? const {},
      );
      final answers = Map<String, dynamic>.from(attempt['answers'] ?? const {});
      final questions = qDocs.docs
          .map((doc) => {'id': doc.id, ...doc.data()})
          .toList();
      final keys = {for (final doc in keyDocs.docs) doc.id: doc.data()};
      final manualQuestions = questions
          .where((q) => {'short_answer', 'essay'}.contains(q['questionType']))
          .toList();

      if (manualQuestions.isNotEmpty) {
        if (!context.mounted) return;
        final scoreControllers = <String, TextEditingController>{};
        final feedbackControllers = <String, TextEditingController>{};
        final checked = <String, bool>{};
        for (final question in manualQuestions) {
          final id = question['id'].toString();
          final old = Map<String, dynamic>.from(manualGrades[id] ?? const {});
          scoreControllers[id] = TextEditingController(
            text: old['score']?.toString() ?? '',
          );
          feedbackControllers[id] = TextEditingController(
            text: old['feedback']?.toString() ?? '',
          );
          checked[id] = old['score'] != null;
        }
        final saveManual = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: const Text('Koreksi isian dan essay'),
              content: SizedBox(
                width: 600,
                child: ListView(
                  shrinkWrap: true,
                  children: manualQuestions.map((q) {
                    final id = q['id'].toString();
                    return Card(
                      color: const Color(0xFFF5F8FC),
                      elevation: 0,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Soal ${q['ordinal']} • ${q['questionType']} • Maks. ${q['points']} poin',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              q['prompt']?.toString() ?? '',
                              style: const TextStyle(fontSize: 12),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Jawaban siswa: ${answers[id] ?? '(kosong)'}',
                              style: const TextStyle(fontSize: 11),
                            ),
                            TextField(
                              controller: scoreControllers[id],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Nilai yang diberikan guru',
                              ),
                            ),
                            TextField(
                              controller: feedbackControllers[id],
                              decoration: const InputDecoration(
                                labelText: 'Catatan untuk siswa',
                              ),
                            ),
                            CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              value: checked[id] ?? false,
                              title: const Text(
                                'Sudah dinilai',
                                style: TextStyle(fontSize: 11),
                              ),
                              onChanged: (v) => setDialogState(
                                () => checked[id] = v ?? false,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('BATAL'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('SIMPAN NILAI'),
                ),
              ],
            ),
          ),
        );
        if (saveManual != true) {
          for (final controller in scoreControllers.values) {
            controller.dispose();
          }
          for (final controller in feedbackControllers.values) {
            controller.dispose();
          }
          return;
        }
        for (final q in manualQuestions) {
          final id = q['id'].toString();
          if (checked[id] == true) {
            final score = double.tryParse(
              scoreControllers[id]!.text.replaceAll(',', '.'),
            );
            final max = (q['points'] as num?)?.toDouble() ?? 1;
            if (score == null || score < 0 || score > max) {
              throw FormatException(
                'Nilai soal ${q['ordinal']} harus antara 0 dan $max.',
              );
            }
            manualGrades[id] = {
              'score': score,
              'feedback': feedbackControllers[id]!.text.trim(),
            };
          } else {
            manualGrades.remove(id);
          }
        }
        for (final controller in scoreControllers.values) {
          controller.dispose();
        }
        for (final controller in feedbackControllers.values) {
          controller.dispose();
        }
      }

      final calculated = _calculateResult(
        questions: questions,
        keys: keys,
        answers: answers,
        manualGrades: manualGrades,
        useIrt: attempt['useIRT'] == true,
      );
      final resultRef = db.collection('attemptResults').doc(attemptId);
      await resultRef.set({
        ...calculated,
        'manualGrades': manualGrades,
        'gradedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      final examSnapshot = await examRef.get();
      final exam = examSnapshot.data() ?? <String, dynamic>{};
      final allowSummary = attempt['showAnswerSummary'] == true;
      final allowKey =
          allowSummary &&
          attempt['showAnswerKey'] == true &&
          exam['showAnswerKey'] == true;
      final studentSummary = <Map<String, dynamic>>[];
      if (allowSummary) {
        for (final row
            in calculated['answerSummary'] as List<Map<String, dynamic>>) {
          final safe = Map<String, dynamic>.from(row);
          if (!allowKey) {
            for (final k in [
              'correctOption',
              'correctOptions',
              'correctAnswers',
              'correctPairs',
              'isCorrect',
              'explanation',
            ]) {
              safe.remove(k);
            }
          }
          studentSummary.add(safe);
        }
      }
      final studentResult = <String, dynamic>{
        'manualPending': calculated['manualPending'],
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (attempt['showScore'] == true && calculated['manualPending'] != true) {
        studentResult.addAll({
          'score': calculated['score'],
          'maxScore': calculated['maxScore'],
          'correctCount': calculated['correctCount'],
          'totalQuestions': calculated['totalQuestions'],
          'scoreSystem': calculated['scoreSystem'],
          if (calculated['theta'] != null) 'theta': calculated['theta'],
          if (calculated['irtScaledScore'] != null)
            'irtScaledScore': calculated['irtScaledScore'],
        });
      }
      if (allowSummary) studentResult['answerSummary'] = studentSummary;
      final studentRef = db.collection('attemptStudentResults').doc(attemptId);
      if (attempt['showScore'] == true || allowSummary) {
        await studentRef.set(studentResult, SetOptions(merge: true));
      } else {
        await studentRef.delete();
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              calculated['manualPending'] == true
                  ? 'Nilai objektif tersimpan. Masih ada jawaban yang perlu dikoreksi.'
                  : 'Penilaian berhasil disimpan.',
            ),
          ),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Penilaian gagal: $error')));
      }
    }
  }
}

List<Map<String, dynamic>> _normalizeQuestions(List<Map<String, dynamic>> raw) {
  final output = <Map<String, dynamic>>[];
  for (var index = 0; index < raw.length; index++) {
    final item = raw[index];
    final rawType =
        (item['question_type'] ??
                item['questionType'] ??
                item['type'] ??
                'single_choice')
            .toString()
            .toLowerCase();
    const aliases = {
      'pg': 'single_choice',
      'pilihan_ganda': 'single_choice',
      'pilihan_ganda_kompleks': 'multiple_choice',
      'benar_salah': 'true_false',
      'menjodohkan': 'matching',
      'isian_singkat': 'short_answer',
      'uraian': 'essay',
    };
    final type = aliases[rawType] ?? rawType;
    const supported = {
      'single_choice',
      'multiple_choice',
      'true_false',
      'matching',
      'short_answer',
      'essay',
    };
    if (!supported.contains(type)) {
      throw FormatException(
        'Jenis soal nomor ${index + 1} tidak didukung: $type',
      );
    }
    final prompt =
        (item['prompt'] ?? item['question'] ?? item['pertanyaan'] ?? '')
            .toString()
            .trim();
    if (prompt.isEmpty) {
      throw FormatException('Pertanyaan nomor ${index + 1} kosong.');
    }
    final id = 'q${(index + 1).toString().padLeft(4, '0')}';
    final mode = (item['grading_mode'] ?? item['gradingMode'] ?? 'partial')
        .toString();
    if (!{'partial', 'all_or_nothing'}.contains(mode)) {
      throw FormatException('Mode penilaian soal ${index + 1} tidak valid.');
    }
    final points = (item['points'] as num?)?.toDouble() ?? 1.0;
    if (points <= 0) {
      throw FormatException(
        'Poin soal ${index + 1} harus lebih besar dari nol.',
      );
    }

    final q = <String, dynamic>{
      'ordinal': index + 1,
      'topic': item['topic'] ?? item['materi'] ?? '',
      'prompt': prompt,
      'questionType': type,
      'gradingMode': mode,
      'points': points,
      if (item['difficulty'] is num)
        'difficulty': (item['difficulty'] as num).toDouble(),
      if (item['imageUrl'] != null) 'imageUrl': item['imageUrl'],
      if (item['imageData'] != null) 'imageData': item['imageData'],
    };
    final key = <String, dynamic>{
      'questionType': type,
      'explanation': item['explanation'] ?? item['pembahasan'] ?? '',
    };

    if (type == 'single_choice' || type == 'multiple_choice') {
      final rawOptions = item['options'] ?? item['choices'];
      if (rawOptions is! Map || rawOptions.length < 2) {
        throw FormatException('Pilihan soal ${index + 1} minimal dua.');
      }
      final options = Map<String, dynamic>.from(
        rawOptions,
      ).map((k, v) => MapEntry(k.toString().toUpperCase(), v.toString()));
      q['options'] = options;
      if (type == 'single_choice') {
        final correct =
            (item['correct_answer'] ??
                    item['correctOption'] ??
                    item['answer'] ??
                    '')
                .toString()
                .toUpperCase();
        if (!options.containsKey(correct)) {
          throw FormatException('Kunci soal ${index + 1} tidak valid.');
        }
        key['correctOption'] = correct;
      } else {
        final correct = item['correct_options'] ?? item['correctOptions'];
        if (correct is! List || correct.isEmpty) {
          throw FormatException(
            'Kunci pilihan ganda kompleks nomor ${index + 1} harus berupa array.',
          );
        }
        final selected = correct.map((e) => e.toString().toUpperCase()).toSet();
        if (!options.keys.toSet().containsAll(selected)) {
          throw FormatException(
            'Kunci pilihan ganda kompleks nomor ${index + 1} tidak sesuai pilihan.',
          );
        }
        key['correctOptions'] = selected.toList();
      }
    } else if (type == 'true_false') {
      final statements = item['statements'];
      if (statements is List && statements.isNotEmpty) {
        final correct = item['correct_answers'] ?? item['correctAnswers'];
        if (correct is! Map || correct.isEmpty) {
          throw FormatException(
            'Benar/salah nomor ${index + 1} harus memiliki correct_answers.',
          );
        }
        final correctMap = Map<String, dynamic>.from(correct);
        for (
          var statementIndex = 0;
          statementIndex < statements.length;
          statementIndex++
        ) {
          final statement = statements[statementIndex];
          final statementMap = statement is Map
              ? Map<String, dynamic>.from(statement)
              : <String, dynamic>{};
          final id = (statementMap['id'] ?? 's${statementIndex + 1}')
              .toString();
          if (correctMap[id] is! bool) {
            throw FormatException(
              'Kunci benar/salah untuk pernyataan $id pada soal ${index + 1} harus boolean.',
            );
          }
        }
        q['statements'] = statements;
        key['correctAnswers'] = correctMap;
      } else {
        dynamic correct =
            item['correct_answer'] ?? item['correctAnswer'] ?? item['answer'];
        if (correct is String) {
          if (['true', 'benar', '1'].contains(correct.toLowerCase())) {
            correct = true;
          } else if (['false', 'salah', '0'].contains(correct.toLowerCase())) {
            correct = false;
          }
        }
        if (correct is! bool) {
          throw FormatException(
            'Kunci benar/salah nomor ${index + 1} harus boolean.',
          );
        }
        key['correctAnswers'] = {'answer': correct};
      }
    } else if (type == 'matching') {
      final left = item['left_items'] ?? item['leftItems'];
      final right = item['right_items'] ?? item['rightItems'];
      final pairs = item['correct_pairs'] ?? item['correctPairs'];
      if (left is! List || right is! List || pairs is! Map || pairs.isEmpty) {
        throw FormatException(
          'Menjodohkan nomor ${index + 1} harus berisi left_items, right_items, correct_pairs.',
        );
      }
      final pairMap = Map<String, dynamic>.from(pairs);
      final leftIds = <String>{
        for (var i = 0; i < left.length; i++)
          (left[i] is Map ? (left[i]['id'] ?? 'l${i + 1}') : 'l${i + 1}')
              .toString(),
      };
      if (!leftIds.containsAll(pairMap.keys.map((key) => key.toString()))) {
        throw FormatException(
          'Kunci pasangan nomor ${index + 1} memiliki ID kiri yang tidak dikenal.',
        );
      }
      q['leftItems'] = left;
      q['rightItems'] = right;
      key['correctPairs'] = pairMap;
    } else {
      q['manualGrading'] = true;
      key['manualGrading'] = true;
    }
    output.add({'id': id, 'question': q, 'key': key});
  }
  return output;
}

void _validateIrt(List<Map<String, dynamic>> questions) {
  for (final item in questions) {
    final question = item['question'] as Map<String, dynamic>;
    final type = question['questionType'];
    final mode = question['gradingMode'];
    if ({'short_answer', 'essay'}.contains(type)) {
      throw const FormatException(
        'IRT Rasch 1PL tidak mendukung isian singkat atau essay manual.',
      );
    }
    if (type != 'single_choice' && mode != 'all_or_nothing') {
      throw const FormatException(
        'IRT memerlukan mode semua-benar untuk soal kompleks, benar/salah, dan menjodohkan.',
      );
    }
    if (question['difficulty'] is! num) {
      throw FormatException(
        'Soal ${item['id']} harus memiliki parameter difficulty Rasch yang sudah dikalibrasi.',
      );
    }
  }
}

Map<String, dynamic> _calculateResult({
  required List<Map<String, dynamic>> questions,
  required Map<String, Map<String, dynamic>> keys,
  required Map<String, dynamic> answers,
  required Map<String, dynamic> manualGrades,
  required bool useIrt,
}) {
  var total = 0.0;
  var maxScore = 0.0;
  var correctCount = 0;
  var pending = false;
  final responses = <MapEntry<int, double>>[];
  final summary = <Map<String, dynamic>>[];

  for (final question in questions) {
    final id = question['id'].toString();
    final q = Map<String, dynamic>.from(question);
    final key = keys[id] ?? {};
    final answer = answers[id];
    final type = (q['questionType'] ?? 'single_choice').toString();
    final mode = (q['gradingMode'] ?? 'partial').toString();
    final points = (q['points'] as num?)?.toDouble() ?? 1.0;
    maxScore += points;
    var earned = 0.0;
    bool? correct;

    if (type == 'single_choice') {
      correct =
          answer != null &&
          answer.toString() == key['correctOption']?.toString();
      earned = correct ? points : 0;
    } else if (type == 'multiple_choice') {
      final expected = (key['correctOptions'] as List? ?? const [])
          .map((e) => e.toString())
          .toSet();
      final selected = (answer as List? ?? const [])
          .map((e) => e.toString())
          .toSet();
      correct =
          expected.isNotEmpty &&
          expected.length == selected.length &&
          expected.containsAll(selected);
      final fraction = mode == 'all_or_nothing'
          ? (correct ? 1.0 : 0.0)
          : (expected.isEmpty
                ? 0.0
                : expected.intersection(selected).length / expected.length);
      earned = points * fraction;
    } else if (type == 'true_false') {
      final expected = Map<String, dynamic>.from(
        key['correctAnswers'] ?? const {},
      );
      final selected = answer is Map
          ? Map<String, dynamic>.from(answer)
          : <String, dynamic>{};
      final matches = expected.keys
          .where((k) => selected[k] == expected[k])
          .length;
      correct = expected.isNotEmpty && matches == expected.length;
      final fraction = mode == 'all_or_nothing'
          ? (correct ? 1.0 : 0.0)
          : (expected.isEmpty ? 0.0 : matches / expected.length);
      earned = points * fraction;
    } else if (type == 'matching') {
      final expected = Map<String, dynamic>.from(
        key['correctPairs'] ?? const {},
      );
      final selected = answer is Map
          ? Map<String, dynamic>.from(answer)
          : <String, dynamic>{};
      final matches = expected.keys
          .where((k) => selected[k]?.toString() == expected[k]?.toString())
          .length;
      correct = expected.isNotEmpty && matches == expected.length;
      final fraction = mode == 'all_or_nothing'
          ? (correct ? 1.0 : 0.0)
          : (expected.isEmpty ? 0.0 : matches / expected.length);
      earned = points * fraction;
    } else {
      final grade = manualGrades[id];
      if (grade is Map && grade['score'] != null) {
        earned = ((grade['score'] as num).toDouble())
            .clamp(0, points)
            .toDouble();
        correct = earned >= points;
      } else {
        pending = true;
      }
    }
    total += earned;
    if (correct == true) correctCount++;

    if (useIrt && correct != null) {
      final difficulty = (key['difficulty'] ?? q['difficulty'] ?? 0) as num;
      responses.add(MapEntry(correct ? 1 : 0, difficulty.toDouble()));
    }

    final row = <String, dynamic>{
      'questionId': id,
      'ordinal': q['ordinal'],
      'questionType': type,
      'prompt': q['prompt'],
      'options': q['options'] ?? {},
      'selectedAnswer': answer,
      'earnedPoints': earned,
      'maxPoints': points,
      'isCorrect': correct,
      'explanation': key['explanation'] ?? '',
      if (type == 'single_choice') 'correctOption': key['correctOption'],
      if (type == 'multiple_choice') 'correctOptions': key['correctOptions'],
      if (type == 'true_false') 'correctAnswers': key['correctAnswers'],
      if (type == 'matching') 'correctPairs': key['correctPairs'],
      if (manualGrades[id] is Map)
        'teacherFeedback': manualGrades[id]['feedback'] ?? '',
    };
    summary.add(row);
  }

  var scoreSystem = 'normal';
  double? theta;
  double? scaled;
  if (useIrt) {
    theta = _estimateTheta(responses);
    scaled = 100 / (1 + _exp(-theta));
    total = scaled;
    maxScore = 100;
    scoreSystem = 'rasch_1pl';
  }
  return {
    'score': double.parse(total.toStringAsFixed(2)),
    'maxScore': double.parse(maxScore.toStringAsFixed(2)),
    'correctCount': correctCount,
    'totalQuestions': questions.length,
    'manualPending': pending,
    'answerSummary': summary,
    'scoreSystem': scoreSystem,
    'theta': theta,
    'irtScaledScore': scaled,
  };
}

double _estimateTheta(List<MapEntry<int, double>> responses) {
  if (responses.isEmpty) return 0;
  final correct = responses.where((entry) => entry.key == 1).length;
  if (correct == 0) return -6;
  if (correct == responses.length) return 6;
  double derivative(double theta) {
    var total = 0.0;
    for (final response in responses) {
      final z = (theta - response.value).clamp(-40.0, 40.0);
      final p = 1 / (1 + _exp(-z));
      total += response.key - p;
    }
    return total;
  }

  var low = -6.0;
  var high = 6.0;
  for (var i = 0; i < 100; i++) {
    final mid = (low + high) / 2;
    if (derivative(mid) > 0) {
      low = mid;
    } else {
      high = mid;
    }
  }
  return (low + high) / 2;
}

double _exp(double value) => math.exp(value.clamp(-40.0, 40.0));

Widget _emptyMessage(String message) => Center(
  child: Padding(
    padding: const EdgeInsets.all(24),
    child: Text(
      message,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.black54),
    ),
  ),
);

String _dateText(DateTime date) {
  final local = date.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(local.day)}-${two(local.month)}-${local.year} ${two(local.hour)}:${two(local.minute)}';
}

DateTime _asDate(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value) ?? DateTime.now();
  return DateTime.now();
}
