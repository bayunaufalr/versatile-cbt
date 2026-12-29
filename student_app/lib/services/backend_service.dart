import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';

import '../app_version.dart';
import 'app_version_service.dart';

/// Akses Firebase yang hanya memakai layanan pada paket Spark.
/// Tidak ada Cloud Functions, Cloud Storage, maupun layanan berbayar lain.
class BackendService {
  static final FirebaseAuth _auth = FirebaseAuth.instance;
  static final FirebaseFirestore _db = FirebaseFirestore.instance;
  static String? _activePlatformSchoolCode;
  static Map<String, dynamic> _lastAccessContext = {};
  static bool _accessLogRecordedForSession = false;
  static Future<void>? _accessLogFuture;
  static const MethodChannel _deviceInfoChannel = MethodChannel(
    'versatile_cbt/security',
  );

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
    'access_logging_consent': data.containsKey('accessLoggingConsent')
        ? data['accessLoggingConsent'] == true
        : null,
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
    _lastAccessContext = {};
    _accessLogRecordedForSession = false;
    _accessLogFuture = null;
    _activePlatformSchoolCode = null;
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
      final role = profile?['role']?.toString() ?? '';
      final allowedRoles = {
        'student',
        'teacher',
        'admin',
        'super_admin',
        'platform_admin',
      };
      final isPlatformAdmin = role == 'platform_admin';
      if (profile == null ||
          (!isPlatformAdmin && profile['schoolCode'] != normalizedSchoolCode) ||
          !allowedRoles.contains(role)) {
        throw Exception(
          'Akun tidak terdaftar pada sekolah dengan kode tersebut.',
        );
      }
      if (isPlatformAdmin) {
        _activePlatformSchoolCode = normalizedSchoolCode;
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
      final schoolData = schoolSnapshot.data();
      if (schoolData == null) {
        throw Exception(
          'Sekolah dengan kode $normalizedSchoolCode tidak ditemukan.',
        );
      }
      if (schoolData['isActive'] == false) {
        throw Exception(
          'Akses sekolah ini sedang dinonaktifkan. Hubungi administrator.',
        );
      }
      final appProfile = _profileToApp(profile, user.uid);
      // Administrator Utama memilih tenant melalui kode sekolah pada layar login.
      appProfile['school_code'] = normalizedSchoolCode;
      appProfile['is_platform_admin'] = isPlatformAdmin;
      appProfile['school_name'] =
          schoolData['schoolName']?.toString().trim().isNotEmpty == true
          ? schoolData['schoolName'].toString().trim()
          : 'Sekolah';
      appProfile['school_logo_url'] = schoolData['logoUrl']?.toString();
      appProfile['school_tagline'] =
          schoolData['tagline']?.toString() ?? 'Sistem Ujian Digital';
      return appProfile;
    } catch (_) {
      _activePlatformSchoolCode = null;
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
    final isPlatformAdmin = data['role'] == 'platform_admin';
    final schoolCode = isPlatformAdmin
        ? (_activePlatformSchoolCode ?? '').trim().toUpperCase()
        : (data['schoolCode']?.toString() ?? '');
    if (schoolCode.isEmpty) {
      throw StateError('Masukkan kode sekolah saat login Administrator Utama.');
    }
    final schoolSnapshot = await _db
        .collection('schools')
        .doc(schoolCode)
        .get();
    final schoolData = schoolSnapshot.data() ?? <String, dynamic>{};
    final profile = _profileToApp(data, user.uid);
    profile['school_code'] = schoolCode;
    profile['is_platform_admin'] = isPlatformAdmin;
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
        ..._lastAccessContext,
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
      ..._lastAccessContext,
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
        !{
          'admin',
          'super_admin',
          'platform_admin',
        }.contains(administratorProfile['role'])) {
      throw StateError('Hanya Administrator yang dapat membuat akun siswa.');
    }

    final schoolCode = administratorProfile['role'] == 'platform_admin'
        ? (_activePlatformSchoolCode ?? '').trim().toUpperCase()
        : (administratorProfile['schoolCode']?.toString().trim() ?? '');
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

  static List<String> _normalizeTargetClasses(String value) {
    final classes = value
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList();
    if (classes.isEmpty) {
      throw ArgumentError('Minimal satu kelas tujuan harus diisi.');
    }
    return classes;
  }

  static Future<Map<String, dynamic>> _currentStaffProfile({
    String? requestedSchoolCode,
  }) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sesi login sudah berakhir.');
    final snapshot = await _db.collection('users').doc(user.uid).get();
    final data = snapshot.data();
    if (data == null ||
        ![
          'admin',
          'super_admin',
          'teacher',
          'platform_admin',
        ].contains(data['role'])) {
      throw StateError(
        'Hanya guru atau Administrator yang dapat mengelola konten.',
      );
    }

    final requestedCode = (requestedSchoolCode ?? '').trim().toUpperCase();
    final storedCode = (data['schoolCode']?.toString() ?? '')
        .trim()
        .toUpperCase();
    final profile = {'uid': user.uid, ...data};

    if (data['role'] == 'platform_admin') {
      // Gunakan tenant yang benar-benar sedang ditampilkan di halaman admin.
      // Cache login hanya menjadi cadangan ketika pemanggil lama tidak mengirim kode.
      final activeSchoolCode = requestedCode.isNotEmpty
          ? requestedCode
          : (_activePlatformSchoolCode ?? '').trim().toUpperCase();
      if (activeSchoolCode.isEmpty) {
        throw StateError(
          'Kode sekolah aktif tidak tersedia. Pilih sekolah yang dikelola lalu coba lagi.',
        );
      }
      final schoolSnapshot = await _db
          .collection('schools')
          .doc(activeSchoolCode)
          .get();
      final schoolData = schoolSnapshot.data();
      if (schoolData == null || schoolData['isActive'] == false) {
        throw StateError(
          'Sekolah $activeSchoolCode tidak ditemukan atau sedang dinonaktifkan.',
        );
      }
      profile['schoolCode'] = activeSchoolCode;
    } else {
      if (storedCode.isEmpty) {
        throw StateError(
          'Kode sekolah pada profil administrator tidak tersedia.',
        );
      }
      if (requestedCode.isNotEmpty && requestedCode != storedCode) {
        throw StateError(
          'Kode sekolah halaman tidak cocok dengan sekolah pada akun yang login.',
        );
      }
      profile['schoolCode'] = storedCode;
    }

    return profile;
  }

  static Future<void> createAssignment({
    String? schoolCode,
    required String title,
    required String description,
    required String subject,
    required String targetClasses,
    required DateTime dueAt,
    int maxAttachmentSizeBytes = 2 * 1024 * 1024,
  }) async {
    final profile = await _currentStaffProfile(requestedSchoolCode: schoolCode);
    final normalizedSubject = subject.trim();
    final subjects = List<String>.from(profile['subjects'] ?? const []);
    if (profile['role'] == 'teacher' && !subjects.contains(normalizedSubject)) {
      throw StateError('Anda tidak memiliki hak untuk mengelola mapel ini.');
    }
    await _db.collection('assignments').add({
      'schoolCode': profile['schoolCode'],
      'title': title.trim(),
      'description': description.trim(),
      'subject': normalizedSubject,
      'targetClasses': _normalizeTargetClasses(targetClasses),
      'dueAt': Timestamp.fromDate(dueAt),
      'maxAttachmentSizeBytes': maxAttachmentSizeBytes
          .clamp(1024 * 1024, 5 * 1024 * 1024)
          .toInt(),
      'maxAttachments': 5,
      'allowedAttachmentTypes': ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png'],
      'isPublished': true,
      'createdBy': profile['uid'],
      'createdByName': profile['fullName'] ?? profile['email'] ?? 'Guru',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<void> createStudentNotification({
    String? schoolCode,
    required String title,
    required String message,
    required String subject,
    required String targetClasses,
  }) async {
    final profile = await _currentStaffProfile(requestedSchoolCode: schoolCode);
    final normalizedSubject = subject.trim();
    final subjects = List<String>.from(profile['subjects'] ?? const []);
    if (profile['role'] == 'teacher' && !subjects.contains(normalizedSubject)) {
      throw StateError('Anda tidak memiliki hak untuk mengelola mapel ini.');
    }
    await _db.collection('notifications').add({
      'schoolCode': profile['schoolCode'],
      'title': title.trim(),
      'message': message.trim(),
      'subject': normalizedSubject,
      'targetClasses': _normalizeTargetClasses(targetClasses),
      'isPublished': true,
      'createdBy': profile['uid'],
      'createdByName': profile['fullName'] ?? profile['email'] ?? 'Guru',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<void> createDiscussionRoom({
    String? schoolCode,
    required String title,
    required String description,
    required String subject,
    required String targetClasses,
  }) async {
    final profile = await _currentStaffProfile(requestedSchoolCode: schoolCode);
    final normalizedSubject = subject.trim();
    final subjects = List<String>.from(profile['subjects'] ?? const []);
    if (profile['role'] == 'teacher' && !subjects.contains(normalizedSubject)) {
      throw StateError('Anda tidak memiliki hak untuk mengelola mapel ini.');
    }
    await _db.collection('discussionRooms').add({
      'schoolCode': profile['schoolCode'],
      'title': title.trim(),
      'description': description.trim(),
      'subject': normalizedSubject,
      'targetClasses': _normalizeTargetClasses(targetClasses),
      'isActive': true,
      'createdBy': profile['uid'],
      'createdByName': profile['fullName'] ?? profile['email'] ?? 'Guru',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Memuat konten siswa memakai schoolCode dan className langsung dari
  /// dokumen profil Firestore milik akun yang sedang login.
  ///
  /// Ini sengaja tidak memakai salinan profile map dari halaman. Firestore
  /// Rules membandingkan nilai query dengan users/{uid}; mengambil nilai dari
  /// dokumen yang sama mencegah perbedaan tipe, spasi, atau data profil lama.
  static Stream<QuerySnapshot<Map<String, dynamic>>> _watchStudentClassContent({
    required String collection,
    required String statusField,
    required String orderByField,
    bool descending = false,
  }) {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream<QuerySnapshot<Map<String, dynamic>>>.error(
        StateError('Sesi login sudah berakhir. Silakan login kembali.'),
      );
    }

    return _db.collection('users').doc(user.uid).snapshots().asyncExpand((
      profileSnapshot,
    ) {
      final profile = profileSnapshot.data();
      if (profile == null) {
        return Stream<QuerySnapshot<Map<String, dynamic>>>.error(
          StateError('Profil siswa tidak ditemukan di Firestore.'),
        );
      }
      if (profile['role'] != 'student') {
        return Stream<QuerySnapshot<Map<String, dynamic>>>.error(
          StateError('Akun yang login bukan akun siswa.'),
        );
      }

      // Gunakan nilai mentah agar tipe String/angka dan spasi tetap sama
      // dengan nilai yang dibaca Firestore Rules dari dokumen profil.
      final profileSchoolCode = profile['schoolCode'];
      final profileClassName = profile['className'];
      if (profileSchoolCode == null ||
          profileSchoolCode.toString().trim().isEmpty ||
          profileClassName is! String ||
          profileClassName.trim().isEmpty) {
        return Stream<QuerySnapshot<Map<String, dynamic>>>.error(
          StateError(
            'Kode sekolah atau kelas pada profil siswa belum lengkap.',
          ),
        );
      }

      return _db
          .collection(collection)
          .where('schoolCode', isEqualTo: profileSchoolCode)
          .where('targetClasses', arrayContains: profileClassName)
          .where(statusField, isEqualTo: true)
          .orderBy(orderByField, descending: descending)
          .snapshots();
    });
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> watchStudentAssignments() {
    return _watchStudentClassContent(
      collection: 'assignments',
      statusField: 'isPublished',
      orderByField: 'dueAt',
    );
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>>
  watchStudentNotifications() {
    return _watchStudentClassContent(
      collection: 'notifications',
      statusField: 'isPublished',
      orderByField: 'createdAt',
      descending: true,
    );
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>>
  watchStudentDiscussionRooms() {
    return _watchStudentClassContent(
      collection: 'discussionRooms',
      statusField: 'isActive',
      orderByField: 'createdAt',
      descending: true,
    );
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> watchDiscussionMessages(
    String roomId,
  ) {
    return _db
        .collection('discussionRooms')
        .doc(roomId)
        .collection('messages')
        .orderBy('createdAt')
        .snapshots();
  }

  static Stream<DocumentSnapshot<Map<String, dynamic>>>
  watchMyAssignmentSubmission(String assignmentId) {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Sesi login sudah berakhir.');
    }
    return _db
        .collection('assignmentSubmissions')
        .doc('${assignmentId}_${user.uid}')
        .snapshots();
  }

  static const int _assignmentChunkByteSize = 450000;
  static const int _maxAssignmentAttachments = 5;
  static const Set<String> _allowedAssignmentExtensions = {
    'pdf',
    'doc',
    'docx',
    'jpg',
    'jpeg',
    'png',
  };

  static Future<void> submitAssignment({
    required Map<String, dynamic> assignment,
    required String answerText,
    List<PlatformFile> attachments = const [],
  }) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sesi login sudah berakhir.');
    final profileSnapshot = await _db.collection('users').doc(user.uid).get();
    final profile = profileSnapshot.data();
    if (profile == null) throw StateError('Profil peserta tidak ditemukan.');
    final assignmentId = assignment['id']?.toString() ?? '';
    if (assignmentId.isEmpty) throw ArgumentError('ID tugas tidak tersedia.');
    final dueAt = assignment['dueAt'];
    if (dueAt is Timestamp && DateTime.now().isAfter(dueAt.toDate())) {
      throw StateError('Tenggat pengumpulan tugas sudah berakhir.');
    }
    final targetClasses = List<String>.from(
      assignment['targetClasses'] ?? const [],
    );
    if (!targetClasses.contains(profile['className'])) {
      throw StateError('Tugas ini bukan untuk kelas Anda.');
    }
    final configuredMaxAttachments =
        (assignment['maxAttachments'] as num?)?.toInt() ??
        _maxAssignmentAttachments;
    final maxAttachments = configuredMaxAttachments.clamp(
      1,
      _maxAssignmentAttachments,
    );
    if (attachments.length > maxAttachments) {
      throw StateError('Maksimal $maxAttachments lampiran per pengumpulan.');
    }
    final configuredFileLimit =
        (assignment['maxAttachmentSizeBytes'] as num?)?.toInt() ??
        2 * 1024 * 1024;
    final perFileLimit = configuredFileLimit.clamp(
      1024 * 1024,
      5 * 1024 * 1024,
    );
    final prepared =
        <
          ({
            PlatformFile file,
            Uint8List bytes,
            String extension,
            String mimeType,
          })
        >[];
    for (final file in attachments) {
      final fileSize = file.lengthSync() ?? await file.length();
      if (fileSize == null || fileSize <= 0) {
        throw StateError(
          'Ukuran file ${file.name} tidak dapat dibaca atau file kosong.',
        );
      }
      final extension =
          file.extension?.toLowerCase() ??
          (file.name.contains('.')
              ? file.name.split('.').last.toLowerCase()
              : '');
      if (!_allowedAssignmentExtensions.contains(extension)) {
        throw StateError(
          'Format ${file.name} tidak didukung. Gunakan PDF, DOC, DOCX, JPG, atau PNG.',
        );
      }
      if (fileSize > perFileLimit) {
        final limitMb = (perFileLimit / (1024 * 1024)).toStringAsFixed(1);
        throw StateError(
          'File ${file.name} melebihi batas $limitMb MB per file.',
        );
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length != fileSize) {
        throw StateError(
          'Isi file ${file.name} tidak lengkap atau tidak dapat dibaca. Pilih ulang file tersebut.',
        );
      }
      prepared.add((
        file: file,
        bytes: bytes,
        extension: extension,
        mimeType: _assignmentMimeType(extension),
      ));
    }

    final submissionId = '${assignmentId}_${user.uid}';
    final submissionRef = _db
        .collection('assignmentSubmissions')
        .doc(submissionId);
    final attachmentMetadata = <Map<String, dynamic>>[];
    final attachmentIds = <String>[];
    for (var index = 0; index < prepared.length; index++) {
      final item = prepared[index];
      final attachmentId = '${DateTime.now().microsecondsSinceEpoch}_$index';
      final chunkCount =
          (item.bytes.length + _assignmentChunkByteSize - 1) ~/
          _assignmentChunkByteSize;
      attachmentIds.add(attachmentId);
      attachmentMetadata.add({
        'id': attachmentId,
        'name': item.file.name,
        'mimeType': item.mimeType,
        'extension': item.extension,
        'sizeBytes': item.bytes.length,
        'chunkCount': chunkCount,
      });
    }

    await submissionRef.set({
      'assignmentId': assignmentId,
      'schoolCode': profile['schoolCode'],
      'subject': assignment['subject'],
      'studentId': user.uid,
      'studentName': profile['fullName'] ?? '',
      'studentNumber': profile['studentNumber'] ?? '',
      'className': profile['className'] ?? '',
      'answerText': answerText.trim(),
      'attachments': attachmentMetadata,
      'attachmentIds': attachmentIds,
      'submittedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
      'status': 'submitted',
    }, SetOptions(merge: true));

    for (var fileIndex = 0; fileIndex < prepared.length; fileIndex++) {
      final item = prepared[fileIndex];
      final attachmentId = attachmentIds[fileIndex];
      final attachmentRef = submissionRef
          .collection('attachments')
          .doc(attachmentId);
      final chunkCount =
          (item.bytes.length + _assignmentChunkByteSize - 1) ~/
          _assignmentChunkByteSize;
      await attachmentRef.set({
        'name': item.file.name,
        'mimeType': item.mimeType,
        'extension': item.extension,
        'sizeBytes': item.bytes.length,
        'chunkCount': chunkCount,
        'createdAt': FieldValue.serverTimestamp(),
      });
      for (var chunkIndex = 0; chunkIndex < chunkCount; chunkIndex++) {
        final start = chunkIndex * _assignmentChunkByteSize;
        final proposedEnd = start + _assignmentChunkByteSize;
        final end = proposedEnd < item.bytes.length
            ? proposedEnd
            : item.bytes.length;
        final chunk = item.bytes.sublist(start, end);
        await attachmentRef
            .collection('chunks')
            .doc(chunkIndex.toString())
            .set({
              'index': chunkIndex,
              'data': base64Encode(chunk),
              'createdAt': FieldValue.serverTimestamp(),
            });
      }
    }
  }

  static String _assignmentMimeType(String extension) => switch (extension) {
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    _ => 'application/octet-stream',
  };

  static Future<Uint8List> downloadAssignmentAttachment({
    required String submissionId,
    required String attachmentId,
  }) async {
    final submissionRef = _db
        .collection('assignmentSubmissions')
        .doc(submissionId);
    final attachmentRef = submissionRef
        .collection('attachments')
        .doc(attachmentId);
    final metadata = await attachmentRef.get();
    final meta = metadata.data();
    if (meta == null) throw StateError('Lampiran tidak ditemukan.');
    final chunks = await attachmentRef
        .collection('chunks')
        .orderBy('index')
        .get();
    final builder = BytesBuilder(copy: false);
    for (final chunk in chunks.docs) {
      final encoded = chunk.data()['data']?.toString() ?? '';
      builder.add(base64Decode(encoded));
    }
    final bytes = builder.takeBytes();
    final expectedLength = (meta['sizeBytes'] as num?)?.toInt();
    if (expectedLength != null && bytes.length != expectedLength) {
      throw StateError('Lampiran tidak lengkap saat diunduh.');
    }
    return bytes;
  }

  static Future<void> sendDiscussionMessage({
    required String roomId,
    required String message,
  }) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sesi login sudah berakhir.');
    final normalizedMessage = message.trim();
    if (normalizedMessage.isEmpty) return;
    if (normalizedMessage.length > 2000) {
      throw ArgumentError('Pesan maksimal 2.000 karakter.');
    }
    final profileSnapshot = await _db.collection('users').doc(user.uid).get();
    final profile = profileSnapshot.data();
    if (profile == null) throw StateError('Profil pengguna tidak ditemukan.');
    await _db
        .collection('discussionRooms')
        .doc(roomId)
        .collection('messages')
        .add({
          'schoolCode': profile['schoolCode'],
          'authorId': user.uid,
          'authorName': profile['fullName'] ?? profile['email'] ?? 'Pengguna',
          'authorRole': profile['role'] ?? 'student',
          'message': normalizedMessage,
          'createdAt': FieldValue.serverTimestamp(),
        });
  }

  static Query<Map<String, dynamic>> _staffContentQuery({
    required String collection,
    required String schoolCode,
    required String role,
    required List<String> subjects,
  }) {
    final normalizedSchoolCode = schoolCode.trim().toUpperCase();
    if (normalizedSchoolCode.isEmpty) {
      throw ArgumentError('Kode sekolah untuk memuat konten belum tersedia.');
    }
    Query<Map<String, dynamic>> query = _db
        .collection(collection)
        .where('schoolCode', isEqualTo: normalizedSchoolCode);
    if (role == 'teacher') {
      final permitted = subjects
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toSet()
          .take(30)
          .toList();
      if (permitted.isEmpty) {
        return query.where('subject', isEqualTo: '__NO_ASSIGNED_SUBJECT__');
      }
      query = query.where('subject', whereIn: permitted);
    }
    return query;
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> watchStaffAssignments({
    required String schoolCode,
    required String role,
    required List<String> subjects,
  }) {
    return _staffContentQuery(
      collection: 'assignments',
      schoolCode: schoolCode,
      role: role,
      subjects: subjects,
    ).snapshots();
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> watchStaffNotifications({
    required String schoolCode,
    required String role,
    required List<String> subjects,
  }) {
    return _staffContentQuery(
      collection: 'notifications',
      schoolCode: schoolCode,
      role: role,
      subjects: subjects,
    ).snapshots();
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> watchStaffDiscussionRooms({
    required String schoolCode,
    required String role,
    required List<String> subjects,
  }) {
    return _staffContentQuery(
      collection: 'discussionRooms',
      schoolCode: schoolCode,
      role: role,
      subjects: subjects,
    ).snapshots();
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>>
  watchAssignmentSubmissions({
    required String assignmentId,
    required String schoolCode,
    required String subject,
  }) {
    return _db
        .collection('assignmentSubmissions')
        .where('schoolCode', isEqualTo: schoolCode)
        .where('assignmentId', isEqualTo: assignmentId)
        .where('subject', isEqualTo: subject)
        .snapshots();
  }

  static Future<void> gradeAssignmentSubmission({
    required String submissionId,
    required num grade,
    required String feedback,
  }) async {
    if (grade < 0 || grade > 100) {
      throw ArgumentError('Nilai harus berada pada rentang 0 sampai 100.');
    }
    final profile = await _currentStaffProfile();
    final subject = await _db
        .collection('assignmentSubmissions')
        .doc(submissionId)
        .get();
    final data = subject.data();
    if (data == null || data['schoolCode'] != profile['schoolCode']) {
      throw StateError('Pengumpulan tugas tidak ditemukan pada sekolah ini.');
    }
    final permittedSubjects = List<String>.from(
      profile['subjects'] ?? const [],
    );
    if (profile['role'] == 'teacher' &&
        !permittedSubjects.contains(data['subject'])) {
      throw StateError('Anda tidak memiliki hak menilai mata pelajaran ini.');
    }
    final user = _auth.currentUser!;
    await subject.reference.update({
      'grade': grade,
      'feedback': feedback.trim(),
      'gradedBy': user.uid,
      'gradedByName': profile['fullName'] ?? profile['email'] ?? 'Guru',
      'gradedAt': FieldValue.serverTimestamp(),
      'status': 'graded',
    });
  }

  static Future<void> createSchool({
    required String schoolCode,
    required String schoolName,
    String tagline = 'Sistem Ujian Digital',
  }) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sesi login sudah berakhir.');
    final adminSnapshot = await _db.collection('users').doc(user.uid).get();
    if (adminSnapshot.data()?['role'] != 'platform_admin') {
      throw StateError('Hanya Administrator Utama yang dapat membuat sekolah.');
    }
    final code = schoolCode.trim().toUpperCase();
    final name = schoolName.trim();
    if (!RegExp(r'^[A-Z0-9_-]{3,32}$').hasMatch(code) || name.isEmpty) {
      throw ArgumentError(
        'Kode sekolah harus 3-32 karakter dan nama sekolah wajib diisi.',
      );
    }
    final reference = _db.collection('schools').doc(code);
    if ((await reference.get()).exists) {
      throw StateError('Kode sekolah $code sudah digunakan.');
    }
    await reference.set({
      'schoolCode': code,
      'schoolName': name,
      'shortName': name,
      'tagline': tagline.trim().isEmpty
          ? 'Sistem Ujian Digital'
          : tagline.trim(),
      'logoUrl': '',
      'isActive': true,
      'createdBy': user.uid,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<void> createSchoolAccount({
    required String schoolCode,
    required String role,
    required String fullName,
    required String email,
    required String password,
    String username = '',
    String studentNumber = '',
    String className = '',
    List<String> subjects = const [],
  }) async {
    final administrator = _auth.currentUser;
    if (administrator == null) throw StateError('Sesi login sudah berakhir.');
    final profileSnapshot = await _db
        .collection('users')
        .doc(administrator.uid)
        .get();
    if (profileSnapshot.data()?['role'] != 'platform_admin') {
      throw StateError(
        'Hanya Administrator Utama yang dapat membuat akun lintas sekolah.',
      );
    }
    if (!{'admin', 'teacher', 'student'}.contains(role)) {
      throw ArgumentError('Jenis akun tidak valid.');
    }
    final code = schoolCode.trim().toUpperCase();
    final school = await _db.collection('schools').doc(code).get();
    if (!school.exists || school.data()?['isActive'] == false) {
      throw StateError('Sekolah tidak ditemukan atau sedang dinonaktifkan.');
    }
    final normalizedEmail = email.trim().toLowerCase();
    if (fullName.trim().isEmpty ||
        !normalizedEmail.contains('@') ||
        password.length < 8) {
      throw ArgumentError(
        'Nama, e-mail valid, dan password minimal 8 karakter wajib diisi.',
      );
    }
    if (role == 'teacher' && subjects.isEmpty) {
      throw ArgumentError('Guru harus diberi minimal satu mata pelajaran.');
    }
    if (role == 'student' &&
        (studentNumber.trim().isEmpty || className.trim().isEmpty)) {
      throw ArgumentError('Nomor siswa dan kelas wajib diisi.');
    }
    final secondaryApp = await Firebase.initializeApp(
      name: 'versatile-account-${DateTime.now().microsecondsSinceEpoch}',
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
        throw StateError('Firebase tidak mengembalikan akun baru.');
      }
      await _db.collection('users').doc(newUser.uid).set({
        'schoolCode': code,
        'role': role,
        'email': normalizedEmail,
        'username': username.trim().isEmpty ? normalizedEmail : username.trim(),
        'fullName': fullName.trim(),
        'studentNumber': role == 'student' ? studentNumber.trim() : null,
        'className': role == 'student' ? className.trim() : null,
        'subjects': role == 'teacher' ? subjects : <String>[],
        'kioskEnabled': false,
        'createdBy': administrator.uid,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      if (newUser != null) {
        try {
          await newUser.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      try {
        await secondaryAuth.signOut();
      } catch (_) {}
      await secondaryApp.delete();
    }
  }

  static Future<void> setAccessLoggingConsent(bool allowed) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sesi login sudah berakhir.');
    await _db.collection('users').doc(user.uid).update({
      'accessLoggingConsent': allowed,
      'accessLoggingConsentAt': FieldValue.serverTimestamp(),
    });
  }

  /// Mencatat IP publik dan perkiraan wilayah jaringan setelah pemberitahuan.
  /// Geolokasi IP adalah perkiraan, bukan posisi GPS perangkat.
  static Future<void> recordAccessLogIfAllowed({
    required Map<String, dynamic> profile,
  }) async {
    if (_accessLogRecordedForSession ||
        profile['access_logging_consent'] != true) {
      return;
    }
    final user = _auth.currentUser;
    if (user == null) return;

    final activeRequest = _accessLogFuture;
    if (activeRequest != null) {
      await activeRequest;
      return;
    }

    final request = _writeAccessLog(user, profile);
    _accessLogFuture = request;
    try {
      await request;
    } finally {
      if (identical(_accessLogFuture, request)) {
        _accessLogFuture = null;
      }
    }
  }

  static Future<void> _writeAccessLog(
    User user,
    Map<String, dynamic> profile,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final request = await client
          .getUrl(Uri.parse('https://ipwho.is/'))
          .timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok) {
        return;
      }
      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map || decoded['success'] != true) {
        return;
      }
      final connection = decoded['connection'] is Map
          ? Map<String, dynamic>.from(decoded['connection'] as Map)
          : <String, dynamic>{};
      final timezone = decoded['timezone'] is Map
          ? Map<String, dynamic>.from(decoded['timezone'] as Map)
          : <String, dynamic>{};
      var deviceInfo = <String, dynamic>{};
      try {
        deviceInfo =
            await _deviceInfoChannel.invokeMapMethod<String, dynamic>(
              'get_device_info',
            ) ??
            <String, dynamic>{};
      } on PlatformException {
        // Model perangkat adalah data tambahan; kegagalannya tidak menghentikan ujian.
      } on MissingPluginException {
        // Build/platform tanpa kanal native tetap dapat digunakan.
      }
      final city = decoded['city']?.toString() ?? '';
      final region = decoded['region']?.toString() ?? '';
      final country = decoded['country']?.toString() ?? '';
      final locationParts = [
        city,
        region,
        country,
      ].where((item) => item.trim().isNotEmpty).toList();
      final accessContext = <String, dynamic>{
        'publicIp': decoded['ip']?.toString() ?? '',
        'ipCity': city,
        'ipRegion': region,
        'ipCountry': country,
        'approxLocation': locationParts.join(', '),
        'isp': connection['isp']?.toString() ?? '',
        'networkOrganization': connection['org']?.toString() ?? '',
        'networkTimezone': timezone['id']?.toString() ?? '',
        'platform': Platform.operatingSystem,
        'osVersion': Platform.operatingSystemVersion,
        'deviceManufacturer': deviceInfo['manufacturer']?.toString() ?? '',
        'deviceModel': deviceInfo['model']?.toString() ?? '',
        'deviceName': deviceInfo['device']?.toString() ?? '',
        'androidRelease': deviceInfo['androidRelease']?.toString() ?? '',
        'androidSdk': deviceInfo['sdkInt'],
        'appVersion': '${AppVersion.versionName}+${AppVersion.buildNumber}',
        'ipProvider': 'ipwho.is',
        'locationPrecision': 'approximate_ip',
      };
      await _db.collection('accessLogs').add({
        'userId': user.uid,
        'userName': profile['full_name'] ?? '',
        'schoolCode': profile['school_code'] ?? '',
        'className': profile['class_name'] ?? '',
        'role': profile['role'] ?? 'student',
        ...accessContext,
        'createdAt': FieldValue.serverTimestamp(),
      });
      _lastAccessContext = accessContext;
      _accessLogRecordedForSession = true;
    } catch (_) {
      // Kegagalan layanan IP tidak boleh menghalangi siswa membuka dashboard/ujian.
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> signOut() async {
    await _auth.signOut();
    _lastAccessContext = {};
    _accessLogRecordedForSession = false;
    _accessLogFuture = null;
    _activePlatformSchoolCode = null;
  }
}
