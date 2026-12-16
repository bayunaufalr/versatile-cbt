import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import 'app_version_service.dart';

/// Akses Firebase yang hanya memakai layanan pada paket Spark.
/// Tidak ada Cloud Functions, Cloud Storage, maupun layanan berbayar lain.
class BackendService {
  static final FirebaseAuth _auth = FirebaseAuth.instance;
  static final FirebaseFirestore _db = FirebaseFirestore.instance;

  static DateTime _dateTime(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return DateTime.parse(value.toString());
  }

  static String _iso(dynamic value) => _dateTime(value).toIso8601String();

  static Map<String, dynamic> _profileToApp(
    Map<String, dynamic> data,
    String uid,
  ) => {
    'user_id': uid,
    'school_code': data['schoolCode'],
    'role': data['role'],
    'username': data['username'],
    'email': data['email'],
    'full_name': data['fullName'],
    'student_number': data['studentNumber'],
    'class_name': data['className'],
    'avatar_url': data['avatarUrl'],
    'kiosk_enabled': data['kioskEnabled'] == true,
    'subjects': List<String>.from(data['subjects'] ?? const []),
    'school_name': data['schoolName'] ?? 'Sekolah',
    'school_logo_url': data['schoolLogoUrl'],
    'school_tagline': data['schoolTagline'] ?? 'Sistem Ujian Digital',
  };

  static Future<Map<String, dynamic>> signInStudent({
    required String schoolCode,
    required String email,
    required String password,
  }) async {
    final profile = await signInAccount(
      schoolCode: schoolCode,
      email: email,
      password: password,
    );
    if (profile['role'] != 'student') {
      await _auth.signOut();
      throw Exception('Akun ini bukan akun siswa.');
    }
    return profile;
  }

  /// Login bersama untuk siswa, guru, admin, dan super admin di APK.
  static Future<Map<String, dynamic>> signInAccount({
    required String schoolCode,
    required String email,
    required String password,
  }) async {
    await AppVersionService.ensureLatest();
    final normalizedSchoolCode = schoolCode.trim().toUpperCase();
    final credential = await _auth.signInWithEmailAndPassword(
      email: email.trim().toLowerCase(),
      password: password,
    );
    final user = credential.user;
    if (user == null) {
      throw Exception('Login gagal. Periksa email dan password.');
    }

    try {
      final snapshot = await _db.collection('users').doc(user.uid).get();
      final profile = snapshot.data();
      final allowedRoles = {'student', 'teacher', 'admin', 'super_admin'};
      if (profile == null ||
          profile['schoolCode'] != normalizedSchoolCode ||
          !allowedRoles.contains(profile['role'])) {
        throw Exception(
          'Akun tidak terdaftar pada sekolah dengan kode tersebut.',
        );
      }
      if (profile['role'] == 'teacher' &&
          (profile['subjects'] is! List ||
              (profile['subjects'] as List).isEmpty)) {
        throw Exception(
          'Akun guru belum diberi mata pelajaran. Hubungi Administrator.',
        );
      }

      final schoolSnapshot = await _db
          .collection('schools')
          .doc(normalizedSchoolCode)
          .get();
      final schoolData = schoolSnapshot.data() ?? <String, dynamic>{};
      if (schoolData['isActive'] == false) {
        throw Exception(
          'Akses sekolah ini sedang dinonaktifkan. Hubungi administrator.',
        );
      }
      final appProfile = _profileToApp(profile, user.uid);
      appProfile['school_name'] =
          schoolData['schoolName']?.toString().trim().isNotEmpty == true
          ? schoolData['schoolName'].toString().trim()
          : 'Sekolah';
      appProfile['school_logo_url'] = schoolData['logoUrl']?.toString();
      appProfile['school_tagline'] =
          schoolData['tagline']?.toString() ?? 'Sistem Ujian Digital';
      return appProfile;
    } catch (_) {
      await _auth.signOut();
      rethrow;
    }
  }

  static bool classCanTakeExam(String? targetClass, String? actualClass) {
    final actual = (actualClass ?? '').trim().toUpperCase();
    final targets = (targetClass ?? '')
        .split(',')
        .map((item) => item.trim().toUpperCase())
        .where((item) => item.isNotEmpty)
        .toList();
    if (targets.isEmpty || targets.contains('SEMUA KELAS')) return true;
    return targets.any(
      (target) => actual == target || actual.startsWith('$target '),
    );
  }

  static Future<void> forceEndAttempt({required String attemptId}) async {
    await AppVersionService.ensureLatest();
    final user = _auth.currentUser;
    if (user == null) throw Exception('Sesi administrator sudah berakhir.');
    final attemptRef = _db.collection('attempts').doc(attemptId);
    await attemptRef.update({
      'status': 'force_ended',
      'endedAt': FieldValue.serverTimestamp(),
      'endedBy': user.uid,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await attemptRef.collection('activity').add({
      'attemptId': attemptId,
      'eventType': 'admin_force_ended',
      'createdAt': FieldValue.serverTimestamp(),
      'adminUid': user.uid,
    });
  }

  static Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    await AppVersionService.ensureLatest();
    final user = _auth.currentUser;
    if (user == null) throw Exception('Silakan login terlebih dahulu.');

    final email = user.email;
    if (email == null || email.isEmpty) {
      throw Exception('Akun ini tidak menggunakan login e-mail dan password.');
    }
    if (newPassword.length < 8) {
      throw Exception('Password baru harus terdiri dari minimal 8 karakter.');
    }
    if (oldPassword == newPassword) {
      throw Exception('Password baru harus berbeda dari password lama.');
    }

    try {
      final credential = EmailAuthProvider.credential(
        email: email,
        password: oldPassword,
      );
      await user.reauthenticateWithCredential(credential);
      await user.updatePassword(newPassword);
      await user.reload();
    } on FirebaseAuthException catch (error) {
      switch (error.code) {
        case 'wrong-password':
        case 'invalid-credential':
          throw Exception('Password lama tidak sesuai.');
        case 'requires-recent-login':
          throw Exception(
            'Sesi perlu diperbarui. Silakan keluar lalu masuk kembali.',
          );
        case 'weak-password':
          throw Exception(
            'Password baru terlalu lemah. Gunakan minimal 8 karakter.',
          );
        case 'too-many-requests':
          throw Exception(
            'Terlalu banyak percobaan. Coba kembali beberapa saat lagi.',
          );
        default:
          throw Exception(
            'Password gagal diubah: ${error.message ?? error.code}',
          );
      }
    }
  }

  static Future<Map<String, dynamic>> loadMyProfile() async {
    await AppVersionService.ensureLatest();
    final user = _auth.currentUser;
    if (user == null) throw Exception('Sesi login sudah berakhir.');
    final snapshot = await _db.collection('users').doc(user.uid).get();
    final data = snapshot.data();
    if (data == null) throw Exception('Profil pengguna tidak ditemukan.');
    final schoolCode = data['schoolCode']?.toString() ?? '';
    final schoolSnapshot = await _db
        .collection('schools')
        .doc(schoolCode)
        .get();
    final schoolData = schoolSnapshot.data() ?? <String, dynamic>{};
    final profile = _profileToApp(data, user.uid);
    profile['school_name'] =
        schoolData['schoolName']?.toString().trim().isNotEmpty == true
        ? schoolData['schoolName'].toString().trim()
        : 'Sekolah';
    profile['school_logo_url'] = schoolData['logoUrl']?.toString();
    profile['school_tagline'] =
        schoolData['tagline']?.toString() ?? 'Sistem Ujian Digital';
    return profile;
  }

  static bool _classMatches(String? targetClass, String? actualClass) =>
      classCanTakeExam(targetClass, actualClass);

  static Future<List<Map<String, dynamic>>> loadExams() async {
    await AppVersionService.ensureLatest();
    final user = _auth.currentUser;
    if (user == null) throw Exception('Sesi login sudah berakhir.');
    final profileSnapshot = await _db.collection('users').doc(user.uid).get();
    final profile = profileSnapshot.data();
    if (profile == null) throw Exception('Profil peserta tidak ditemukan.');

    final result = await _db
        .collection('exams')
        .where('schoolCode', isEqualTo: profile['schoolCode'])
        .where('isPublished', isEqualTo: true)
        .orderBy('startsAt')
        .get();

    final exams = result.docs.map((doc) {
      final data = doc.data();
      return <String, dynamic>{
        'id': doc.id,
        'title': data['title'],
        'subject': data['subject'],
        'created_by_name': data['createdByName'] ?? 'Guru/Admin',
        'created_by_email': data['createdByEmail'] ?? '',
        'use_irt': data['useIRT'] == true,
        'class_name': data['className'],
        'instructions': data['instructions'],
        'duration_minutes': data['durationMinutes'],
        'minimum_duration_minutes':
            (data['minimumDurationMinutes'] as num?)?.toInt() ?? 70,
        'question_count': data['questionCount'],
        'starts_at': _iso(data['startsAt']),
        'ends_at': _iso(data['endsAt']),
        'requires_password': data['requiresPassword'] == true,
        'password_proof': data['passwordProof'],
        'allow_retake': data['allowRetake'] == true,
        'max_attempts': data['maxAttempts'] ?? 1,
        'show_score': data['showScore'] == true,
        'show_answer_summary': data['showAnswerSummary'] == true,
        'show_answer_key': data['showAnswerKey'] == true,
        'require_kiosk': data['requireKiosk'] == true,
        'is_published': data['isPublished'] == true,
      };
    }).toList();

    return exams
        .where(
          (exam) => _classMatches(
            exam['class_name']?.toString(),
            profile['className']?.toString(),
          ),
        )
        .toList();
  }

  static Uint8List _pbkdf2Sha256(
    String password,
    Uint8List salt,
    int iterations,
  ) {
    final hmac = Hmac(sha256, utf8.encode(password));
    final firstBlock = Uint8List.fromList([...salt, 0, 0, 0, 1]);
    var current = hmac.convert(firstBlock).bytes;
    final result = Uint8List.fromList(current);
    for (var i = 1; i < iterations; i++) {
      current = hmac.convert(current).bytes;
      for (var j = 0; j < result.length; j++) {
        result[j] ^= current[j];
      }
    }
    return result;
  }

  static String _toHex(List<int> bytes) =>
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  /// Pemeriksaan password ini merupakan penghalang akses dasar pada Spark.
  /// Verifier berada pada dokumen ujian yang dapat dibaca siswa; karena tidak
  /// ada backend tepercaya pada Spark, fitur ini bukan proteksi anti-bypass.
  static bool _verifyExamPassword(String password, dynamic proofValue) {
    if (proofValue is! Map) return false;
    try {
      final proof = Map<String, dynamic>.from(proofValue);
      final salt = Uint8List.fromList(
        List<int>.generate(
          (proof['salt'] as String).length ~/ 2,
          (index) => int.parse(
            (proof['salt'] as String).substring(index * 2, index * 2 + 2),
            radix: 16,
          ),
        ),
      );
      final iterations = (proof['iterations'] as num).toInt();
      if (iterations < 10000 || iterations > 500000) return false;
      final actual = _toHex(_pbkdf2Sha256(password, salt, iterations));
      final expected = proof['hash'].toString().toLowerCase();
      return actual.length == expected.length &&
          constantTimeBytesEquality(utf8.encode(actual), utf8.encode(expected));
    } catch (_) {
      return false;
    }
  }

  static bool constantTimeBytesEquality(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  static Future<String> startExam({
    required String examId,
    String? password,
  }) async {
    await AppVersionService.ensureLatest();
    final user = _auth.currentUser;
    if (user == null) throw Exception('Silakan login kembali.');

    final profileSnapshot = await _db.collection('users').doc(user.uid).get();
    final profile = profileSnapshot.data();
    if (profile == null || profile['role'] != 'student') {
      throw Exception('Profil siswa tidak ditemukan.');
    }

    final examSnapshot = await _db.collection('exams').doc(examId).get();
    final exam = examSnapshot.data();
    if (exam == null ||
        exam['schoolCode'] != profile['schoolCode'] ||
        exam['isPublished'] != true) {
      throw Exception('Ujian tidak ditemukan atau belum dipublikasikan.');
    }
    if (!_classMatches(
      exam['className']?.toString(),
      profile['className']?.toString(),
    )) {
      throw Exception('Ujian ini bukan untuk kelas Anda.');
    }

    final now = DateTime.now();
    final startsAt = _dateTime(exam['startsAt']);
    final endsAt = _dateTime(exam['endsAt']);
    if (now.isBefore(startsAt)) throw Exception('Ujian belum dimulai.');
    if (now.isAfter(endsAt)) throw Exception('Waktu ujian sudah berakhir.');

    if (exam['requiresPassword'] == true) {
      if (password == null ||
          !_verifyExamPassword(password, exam['passwordProof'])) {
        throw Exception('Password ujian salah.');
      }
    }

    final attemptsSnapshot = await _db
        .collection('attempts')
        .where('studentId', isEqualTo: user.uid)
        .get();
    final ownAttempts =
        attemptsSnapshot.docs
            .where((doc) => doc.data()['examId'] == examId)
            .toList()
          ..sort(
            (a, b) => ((a.data()['attemptNumber'] ?? 0) as num).compareTo(
              (b.data()['attemptNumber'] ?? 0) as num,
            ),
          );

    final active = ownAttempts
        .where((doc) => doc.data()['status'] == 'in_progress')
        .toList();
    if (active.isNotEmpty) return active.last.id;

    final usedAttempts = ownAttempts.length;
    final allowRetake = exam['allowRetake'] == true;
    final maxAttempts = (exam['maxAttempts'] ?? 1) as num;
    if (!allowRetake && usedAttempts >= 1) {
      throw Exception('Anda sudah pernah mengerjakan ujian ini.');
    }
    if (allowRetake && maxAttempts > 0 && usedAttempts >= maxAttempts) {
      throw Exception('Batas percobaan ujian telah tercapai.');
    }

    final duration = (exam['durationMinutes'] as num).toInt();
    final calculatedDeadline = now.add(Duration(minutes: duration));
    final deadline = calculatedDeadline.isBefore(endsAt)
        ? calculatedDeadline
        : endsAt;
    final configuredMinimum =
        (exam['minimumDurationMinutes'] as num?)?.toInt() ?? 70;
    final minimumMinutes = configuredMinimum.clamp(0, duration).toInt();
    final attemptRef = _db.collection('attempts').doc();
    await attemptRef.set({
      'schoolCode': profile['schoolCode'],
      'examId': examId,
      'examTitle': exam['title'],
      'subject': exam['subject'],
      'createdBy': exam['createdBy'],
      'createdByName': exam['createdByName'] ?? 'Guru/Admin',
      'studentId': user.uid,
      'studentEmail': user.email,
      'studentName': profile['fullName'] ?? '',
      'studentNumber': profile['studentNumber'] ?? profile['username'] ?? '',
      'className': profile['className'] ?? '',
      'attemptNumber': usedAttempts + 1,
      'startedAt': FieldValue.serverTimestamp(),
      'deadlineAt': Timestamp.fromDate(deadline),
      'minimumDurationMinutes': minimumMinutes,
      'submittedAt': null,
      'status': 'in_progress',
      'answers': <String, dynamic>{},
      'showScore': exam['showScore'] == true,
      'showAnswerSummary': exam['showAnswerSummary'] == true,
      'showAnswerKey': exam['showAnswerKey'] == true,
      'useIRT': exam['useIRT'] == true,
      'totalQuestions': exam['questionCount'] ?? 0,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    try {
      await attemptRef.collection('activity').add({
        'attemptId': attemptRef.id,
        'eventType': 'exam_started',
        'studentName': profile['fullName'] ?? '',
        'className': profile['className'] ?? '',
        'subject': exam['subject'] ?? '',
        'examTitle': exam['title'] ?? '',
        'createdAt': FieldValue.serverTimestamp(),
        'clientAt': Timestamp.now(),
      });
    } catch (_) {
      // Log awal bersifat tambahan; pembuatan sesi tetap harus berhasil.
    }
    return attemptRef.id;
  }

  static Future<Map<String, dynamic>> loadAttempt(String attemptId) async {
    await AppVersionService.ensureLatest();
    final snapshot = await _db.collection('attempts').doc(attemptId).get();
    final data = snapshot.data();
    if (data == null) throw Exception('Percobaan ujian tidak ditemukan.');
    if (data['studentId'] != _auth.currentUser?.uid) {
      throw Exception('Percobaan ini bukan milik akun Anda.');
    }
    return {
      'id': snapshot.id,
      'deadline_at': _iso(data['deadlineAt']),
      'started_at': _iso(data['startedAt']),
      'answers': Map<String, dynamic>.from(data['answers'] ?? {}),
      'status': data['status'],
      'attempt_number': data['attemptNumber'] ?? 1,
    };
  }

  static Future<List<Map<String, dynamic>>> loadQuestions(
    String examId, {
    String? attemptId,
  }) async {
    if (attemptId == null || attemptId.isEmpty) {
      throw Exception('ID percobaan ujian tidak tersedia.');
    }
    final attempt = await loadAttempt(attemptId);
    if (attempt['status'] != 'in_progress') {
      throw Exception('Ujian sudah dikumpulkan.');
    }
    final result = await _db
        .collection('exams')
        .doc(examId)
        .collection('questions')
        .orderBy('ordinal')
        .get();
    return result.docs
        .map((doc) => <String, dynamic>{'id': doc.id, ...doc.data()})
        .toList();
  }

  static Future<void> saveAnswers({
    required String attemptId,
    required Map<String, dynamic> answers,
  }) async {
    await AppVersionService.ensureLatest();
    final user = _auth.currentUser;
    if (user == null) throw Exception('Silakan login kembali.');
    final cleaned = <String, dynamic>{};
    for (final entry in answers.entries) {
      final answer = entry.value;
      final supported =
          answer is String ||
          answer is bool ||
          answer is num ||
          answer is List ||
          answer is Map;
      if (!RegExp(r'^q\d{4}$').hasMatch(entry.key) || !supported) {
        throw Exception('Format jawaban tidak valid.');
      }
      cleaned[entry.key] = answer;
    }
    await _db.collection('attempts').doc(attemptId).update({
      'answers': cleaned,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<Map<String, dynamic>> submitAttempt({
    required String attemptId,
    required Map<String, dynamic> answers,
    required List<Map<String, dynamic>> questions,
    String? activeQuestionId,
    int? activeQuestionOrdinal,
  }) async {
    await AppVersionService.ensureLatest();
    final ref = _db.collection('attempts').doc(attemptId);
    final snapshot = await ref.get();
    final data = snapshot.data();
    if (data == null || data['studentId'] != _auth.currentUser?.uid) {
      throw Exception('Percobaan ujian tidak ditemukan.');
    }
    if (data['status'] == 'in_progress') {
      final deadline = _dateTime(data['deadlineAt']);
      final isPastDeadline = DateTime.now().isAfter(deadline);

      // Sebelum tenggat, simpan pilihan terakhir terlebih dahulu.
      // Setelah tenggat, hanya status submit yang dikirim; jawaban terakhir
      // yang sudah tersimpan tidak boleh diubah lagi.
      if (!isPastDeadline) {
        try {
          await saveAnswers(attemptId: attemptId, answers: answers);
        } catch (error) {
          final latestSnapshot = await ref.get();
          final latestData = latestSnapshot.data();
          if (latestData == null ||
              DateTime.now().isBefore(_dateTime(latestData['deadlineAt']))) {
            rethrow;
          }
        }
      }

      // Catat soal yang sedang tampil saat peserta menekan tombol submit.
      // Peristiwa ditulis sebelum status attempt berubah agar Rules mengizinkan.
      try {
        await ref.collection('activity').add({
          'attemptId': attemptId,
          'eventType': 'student_submitted',
          'questionId': activeQuestionId,
          'questionOrdinal': activeQuestionOrdinal,
          'createdAt': FieldValue.serverTimestamp(),
          'clientAt': Timestamp.now(),
        });
      } catch (_) {
        // Kegagalan log tidak boleh menggagalkan pengumpulan jawaban.
      }
      await ref.update({
        'status': 'submitted',
        'submittedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (data['showAnswerSummary'] == true) {
        final summaryRef = _db
            .collection('attemptStudentResults')
            .doc(attemptId);
        final existingSummary = await summaryRef.get();
        if (!existingSummary.exists) {
          final answerSummary = <Map<String, dynamic>>[];
          var summaryImageBudget = 0;
          for (final question in questions) {
            final questionId = question['id']?.toString() ?? '';
            final row = <String, dynamic>{
              'questionId': questionId,
              'ordinal': question['ordinal'] ?? 0,
              'prompt': question['prompt']?.toString() ?? '',
              'questionType': question['questionType'] ?? 'single_choice',
              'options': Map<String, dynamic>.from(
                question['options'] as Map? ?? const {},
              ),
              if ((question['imageUrl']?.toString() ?? '').isNotEmpty)
                'imageUrl': question['imageUrl'],
              'selectedOption': answers[questionId],
              'selectedAnswer': answers[questionId],
            };
            final imageData = question['imageData']?.toString();
            if (imageData != null &&
                imageData.isNotEmpty &&
                summaryImageBudget + imageData.length <= 400000) {
              row['imageData'] = imageData;
              summaryImageBudget += imageData.length;
            }
            answerSummary.add(row);
          }
          try {
            await summaryRef.set({
              'answerSummary': answerSummary,
              'createdAt': FieldValue.serverTimestamp(),
            });
          } catch (_) {
            // Pengumpulan ujian sudah berhasil. Ringkasan adalah fitur tambahan;
            // kegagalan menulisnya tidak boleh membuat siswa mengulang submit.
          }
        }
      }
    }
    final resultSnapshot = await ref.get();
    final result = resultSnapshot.data() ?? data;
    final showScore = result['showScore'] == true;
    final showSummary = result['showAnswerSummary'] == true;
    final showKey = result['showAnswerKey'] == true;
    Map<String, dynamic>? scoreData;
    if ((showScore || showSummary) && result['status'] == 'submitted') {
      final scoreSnapshot = await _db
          .collection('attemptStudentResults')
          .doc(attemptId)
          .get();
      scoreData = scoreSnapshot.data();
    }
    final summary = (scoreData?['answerSummary'] as List? ?? const []).map((
      item,
    ) {
      final row = Map<String, dynamic>.from(item as Map);
      if (!showKey) {
        row.remove('correctOption');
        row.remove('correctOptions');
        row.remove('correctAnswers');
        row.remove('correctPairs');
        row.remove('isCorrect');
        row.remove('explanation');
      }
      return row;
    }).toList();
    return {
      'show_score': showScore,
      'score': showScore && scoreData != null ? scoreData['score'] : null,
      'max_score': showScore && scoreData != null
          ? scoreData['maxScore']
          : null,
      'correct_count': showScore && scoreData != null
          ? scoreData['correctCount']
          : null,
      'total_questions':
          scoreData?['totalQuestions'] ?? result['totalQuestions'],
      'score_pending': showScore && scoreData == null,
      'show_answer_summary': showSummary,
      'show_answer_key': showKey,
      'answer_summary': showSummary ? summary : const [],
    };
  }

  /// Mencatat aktivitas ujian dengan ID dokumen soal, bukan NIS/UID siswa.
  /// Log ini merupakan laporan dari perangkat siswa, bukan bukti forensik.
  static Future<void> logAttemptEvent({
    required String attemptId,
    required String eventType,
    String? questionId,
    int? questionOrdinal,
    String? appLifecycleState,
    int? durationSeconds,
    Map<String, dynamic>? eventDetails,
  }) async {
    final user = _auth.currentUser;
    if (user == null) return;
    final attemptRef = _db.collection('attempts').doc(attemptId);
    final snapshot = await attemptRef.get();
    final data = snapshot.data();
    if (data == null ||
        data['studentId'] != user.uid ||
        data['status'] != 'in_progress') {
      return;
    }
    await attemptRef.collection('activity').add({
      'attemptId': attemptId,
      'eventType': eventType,
      'questionId': questionId,
      'questionOrdinal': questionOrdinal,
      'appLifecycleState': appLifecycleState,
      if (durationSeconds != null) 'durationSeconds': durationSeconds,
      if (eventDetails != null) 'eventDetails': eventDetails,
      'studentName': data['studentName'] ?? '',
      'className': data['className'] ?? '',
      'subject': data['subject'] ?? '',
      'examTitle': data['examTitle'] ?? '',
      'createdAt': FieldValue.serverTimestamp(),
      'clientAt': Timestamp.now(),
    });
  }

  /// Membuat akun Authentication siswa tanpa mengganti sesi administrator.
  /// Authentication dibuat melalui FirebaseApp sekunder, sedangkan profil
  /// Firestore ditulis menggunakan sesi administrator pada aplikasi utama.
  static Future<void> createStudentAccount({
    required String fullName,
    required String email,
    required String password,
    required String studentNumber,
    required String className,
  }) async {
    final administrator = _auth.currentUser;
    if (administrator == null) {
      throw StateError(
        'Sesi administrator sudah berakhir. Silakan login kembali.',
      );
    }

    final administratorSnapshot = await _db
        .collection('users')
        .doc(administrator.uid)
        .get();
    final administratorProfile = administratorSnapshot.data();
    if (administratorProfile == null ||
        !{'admin', 'super_admin'}.contains(administratorProfile['role'])) {
      throw StateError('Hanya Administrator yang dapat membuat akun siswa.');
    }

    final schoolCode =
        administratorProfile['schoolCode']?.toString().trim() ?? '';
    if (schoolCode.isEmpty) {
      throw StateError('Kode sekolah Administrator tidak ditemukan.');
    }

    final normalizedName = fullName.trim();
    final normalizedEmail = email.trim().toLowerCase();
    final normalizedStudentNumber = studentNumber.trim();
    final normalizedClassName = className.trim();
    if (normalizedName.isEmpty ||
        !normalizedEmail.contains('@') ||
        password.length < 8 ||
        normalizedStudentNumber.isEmpty ||
        normalizedClassName.isEmpty) {
      throw ArgumentError(
        'Lengkapi nama, e-mail, password minimal 8 karakter, nomor siswa, dan kelas.',
      );
    }

    final secondaryAppName =
        'versatile-student-${DateTime.now().microsecondsSinceEpoch}';
    final secondaryApp = await Firebase.initializeApp(
      name: secondaryAppName,
      options: Firebase.app().options,
    );
    final secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);
    User? newUser;
    try {
      final credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: normalizedEmail,
        password: password,
      );
      newUser = credential.user;
      if (newUser == null) {
        throw StateError(
          'Firebase Authentication tidak mengembalikan akun baru.',
        );
      }

      await _db.collection('users').doc(newUser.uid).set({
        'schoolCode': schoolCode,
        'role': 'student',
        'email': normalizedEmail,
        'username': normalizedStudentNumber,
        'fullName': normalizedName,
        'studentNumber': normalizedStudentNumber,
        'className': normalizedClassName,
        'subjects': <String>[],
        'kioskEnabled': false,
        'createdBy': administrator.uid,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      // Jika profil Firestore gagal dibuat, jangan tinggalkan akun Auth yatim.
      if (newUser != null) {
        try {
          await newUser.delete();
        } catch (_) {
          // Error asli tetap diteruskan agar penyebab utama terlihat.
        }
      }
      rethrow;
    } finally {
      try {
        await secondaryAuth.signOut();
      } catch (_) {
        // Pembersihan sesi sekunder bersifat best-effort.
      }
      await secondaryApp.delete();
    }
  }

  static Future<void> setKioskPreference(bool enabled) async {
    await AppVersionService.ensureLatest();
    final user = _auth.currentUser;
    if (user == null) throw Exception('Sesi login sudah berakhir.');
    await _db.collection('users').doc(user.uid).update({
      'kioskEnabled': enabled,
    });
  }

  static Future<Map<String, dynamic>> getMyExamResult(String attemptId) async {
    await AppVersionService.ensureLatest();
    final snapshot = await _db.collection('attempts').doc(attemptId).get();
    final data = snapshot.data();
    if (data == null || data['studentId'] != _auth.currentUser?.uid) {
      throw Exception('Hasil ujian tidak ditemukan.');
    }

    final showScore = data['showScore'] == true;
    final showSummary = data['showAnswerSummary'] == true;
    final showKey = data['showAnswerKey'] == true;
    Map<String, dynamic>? scoreData;
    if ((showScore || showSummary) && data['status'] == 'submitted') {
      final scoreSnapshot = await _db
          .collection('attemptStudentResults')
          .doc(attemptId)
          .get();
      scoreData = scoreSnapshot.data();
    }
    final summary = (scoreData?['answerSummary'] as List? ?? const []).map((
      item,
    ) {
      final row = Map<String, dynamic>.from(item as Map);
      if (!showKey) {
        row.remove('correctOption');
        row.remove('correctOptions');
        row.remove('correctAnswers');
        row.remove('correctPairs');
        row.remove('isCorrect');
        row.remove('explanation');
      }
      return row;
    }).toList();
    return {
      'show_score': showScore,
      'score': showScore && scoreData != null ? scoreData['score'] : null,
      'max_score': showScore && scoreData != null
          ? scoreData['maxScore']
          : null,
      'correct_count': showScore && scoreData != null
          ? scoreData['correctCount']
          : null,
      'total_questions': scoreData?['totalQuestions'] ?? data['totalQuestions'],
      'score_pending': showScore && scoreData == null,
      'show_answer_summary': showSummary,
      'show_answer_key': showKey,
      'answer_summary': showSummary ? summary : const [],
    };
  }

  static Future<List<Map<String, dynamic>>> loadMyAttempts() async {
    await AppVersionService.ensureLatest();
    final user = _auth.currentUser;
    if (user == null) return [];
    final result = await _db
        .collection('attempts')
        .where('studentId', isEqualTo: user.uid)
        .get();
    final attempts = result.docs.map((doc) {
      final data = doc.data();
      return <String, dynamic>{
        'id': doc.id,
        'exam_id': data['examId'],
        'attempt_number': data['attemptNumber'] ?? 1,
        'started_at': _iso(data['startedAt']),
        'submitted_at': data['submittedAt'] == null
            ? null
            : _iso(data['submittedAt']),
        'status': data['status'],
      };
    }).toList();
    attempts.sort((left, right) {
      final leftDate = DateTime.parse(left['started_at'] as String);
      final rightDate = DateTime.parse(right['started_at'] as String);
      return rightDate.compareTo(leftDate);
    });
    return attempts;
  }

  static Future<void> signOut() => _auth.signOut();
}
