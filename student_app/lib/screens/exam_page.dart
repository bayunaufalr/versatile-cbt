import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_theme.dart';
import '../services/backend_service.dart';
import '../services/kiosk_service.dart';
import '../widgets/question_content.dart';
import '../widgets/question_answer_input.dart';
import 'submitted_page.dart';

class ExamPage extends StatefulWidget {
  const ExamPage({
    super.key,
    required this.exam,
    required this.profile,
    required this.attemptId,
    required this.deadlineAt,
    required this.startedAt,
    required this.questions,
    required this.initialAnswers,
  });

  final Map<String, dynamic> exam;
  final Map<String, dynamic> profile;
  final String attemptId;
  final DateTime deadlineAt;
  final DateTime startedAt;
  final List<Map<String, dynamic>> questions;
  final Map<String, dynamic> initialAnswers;

  @override
  State<ExamPage> createState() => _ExamPageState();
}

class _ExamPageState extends State<ExamPage> with WidgetsBindingObserver {
  static const MethodChannel _securityChannel = MethodChannel(
    'versatile_cbt/security',
  );
  Timer? _timer;
  Map<String, dynamic> _answers = {};
  int _currentIndex = 0;
  int _remainingSeconds = 0;
  bool _submitting = false;
  bool _allowPop = false;
  bool _savingAnswer = false;
  bool _savingFailed = false;
  bool _autoSubmitFailed = false;
  bool _questionNavigatorExpanded = false;
  Future<void> _saveQueue = Future<void>.value();
  int _lastStatusCheckSecond = -1;
  bool _forceEndHandled = false;
  DateTime _lastHeartbeat = DateTime.fromMillisecondsSinceEpoch(0);
  String? _loggedQuestionId;
  int? _loggedQuestionOrdinal;
  DateTime _questionOpenedAt = DateTime.now();

  Map<String, dynamic> get _currentQuestion => widget.questions[_currentIndex];

  // Durasi minimal dapat diatur per ujian. Ujian lama tetap memakai 70 menit.
  int get _minimumElapsedSecondsForManualSubmit =>
      (((widget.exam['minimum_duration_minutes'] ?? 70) as num).toInt()) * 60;
  int get _elapsedSeconds =>
      DateTime.now().difference(widget.startedAt).inSeconds;
  bool get _canManuallySubmit =>
      _elapsedSeconds >= _minimumElapsedSecondsForManualSubmit;
  String get _attemptId => widget.attemptId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _securityChannel.setMethodCallHandler(_handleNativeSecurityEvent);
    _answers = Map<String, dynamic>.from(widget.initialAnswers);
    unawaited(_logCurrentQuestion('question_open'));
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  Future<void> _handleNativeSecurityEvent(MethodCall call) async {
    if (call.method == 'overlay_touch_detected' ||
        call.method == 'screen_capture_detected') {
      await BackendService.logAttemptEvent(
        attemptId: _attemptId,
        eventType: call.method,
        questionId: _currentQuestion['id']?.toString(),
        questionOrdinal:
            (_currentQuestion['ordinal'] as num?)?.toInt() ?? _currentIndex + 1,
        eventDetails: call.arguments is Map
            ? Map<String, dynamic>.from(call.arguments as Map)
            : null,
      );
    }
  }

  @override
  void dispose() {
    _securityChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final event = switch (state) {
      AppLifecycleState.resumed => 'app_resumed',
      AppLifecycleState.inactive => 'app_inactive',
      AppLifecycleState.paused => 'app_background',
      AppLifecycleState.detached => 'app_detached',
      AppLifecycleState.hidden => 'app_hidden',
    };
    unawaited(
      BackendService.logAttemptEvent(
        attemptId: _attemptId,
        eventType: event,
        questionId: _currentQuestion['id']?.toString(),
        questionOrdinal:
            (_currentQuestion['ordinal'] as num?)?.toInt() ?? _currentIndex + 1,
        appLifecycleState: state.name,
      ),
    );
    if (state == AppLifecycleState.resumed) {
      _autoSubmitFailed = false;
      _tick();
      unawaited(_checkForcedEnd());
    }
  }

  Future<void> _logCurrentQuestion(String eventType) async {
    if (widget.questions.isEmpty || _currentIndex >= widget.questions.length) {
      return;
    }
    final question = widget.questions[_currentIndex];
    try {
      if (eventType == 'question_open') {
        if (_loggedQuestionId != null) {
          final seconds = DateTime.now()
              .difference(_questionOpenedAt)
              .inSeconds
              .clamp(0, 86400);
          await BackendService.logAttemptEvent(
            attemptId: _attemptId,
            eventType: 'question_duration',
            questionId: _loggedQuestionId,
            questionOrdinal: _loggedQuestionOrdinal,
            durationSeconds: seconds,
          );
        }
        _loggedQuestionId = question['id']?.toString();
        _loggedQuestionOrdinal =
            (question['ordinal'] as num?)?.toInt() ?? _currentIndex + 1;
        _questionOpenedAt = DateTime.now();
      }
      await BackendService.logAttemptEvent(
        attemptId: _attemptId,
        eventType: eventType,
        questionId: question['id']?.toString(),
        questionOrdinal:
            (question['ordinal'] as num?)?.toInt() ?? _currentIndex + 1,
      );
    } catch (_) {
      // Kegagalan log tidak boleh menghentikan pengerjaan soal.
    }
  }

  Future<void> _returnToFirstQuestion() async {
    if (_submitting || _savingAnswer) return;
    await _saveQueue;
    if (!mounted) return;
    setState(() {
      _currentIndex = 0;
      _questionNavigatorExpanded = false;
    });
    unawaited(_logCurrentQuestion('question_open'));
  }

  Future<void> _checkForcedEnd() async {
    if (_forceEndHandled || !mounted || _submitting) return;
    try {
      final attempt = await BackendService.loadAttempt(_attemptId);
      if (!mounted || _forceEndHandled) return;
      if (attempt['status'] == 'force_ended') {
        _forceEndHandled = true;
        setState(() => _submitting = true);
        await KioskService.stop();
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => SubmittedPage(
              profile: widget.profile,
              exam: widget.exam,
              result: const {'show_score': false, 'force_ended': true},
              attemptId: _attemptId,
            ),
          ),
        );
      }
    } catch (_) {
      // Koneksi yang terputus tidak boleh dianggap sebagai kecurangan.
    }
  }

  void _tick() {
    if (!mounted || _submitting) return;
    final now = DateTime.now();
    if (now.difference(_lastHeartbeat).inSeconds >= 30) {
      _lastHeartbeat = now;
      unawaited(_logCurrentQuestion('heartbeat'));
    }
    final nowSecond = now.second;
    if (nowSecond % 5 == 0 && nowSecond != _lastStatusCheckSecond) {
      _lastStatusCheckSecond = nowSecond;
      unawaited(_checkForcedEnd());
    }
    final remaining = widget.deadlineAt.difference(DateTime.now()).inSeconds;
    setState(() => _remainingSeconds = remaining > 0 ? remaining : 0);
    if (remaining <= 0 && !_autoSubmitFailed) {
      unawaited(_submit(automatic: true));
    }
  }

  String _formatTime(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _saveAnswer(dynamic answer, {bool advanceAfterSave = false}) async {
    if (_submitting || _savingAnswer || _remainingSeconds <= 0) return;

    final questionId = _currentQuestion['id'] as String;
    final questionIndex = _currentIndex;
    setState(() {
      _answers[questionId] = answer;
      _savingFailed = false;
      _savingAnswer = true;
    });

    final snapshot = Map<String, dynamic>.from(_answers);
    var saved = false;

    _saveQueue = _saveQueue.then((_) async {
      try {
        await BackendService.saveAnswers(
          attemptId: _attemptId,
          answers: snapshot,
        );
        saved = true;
      } catch (_) {
        saved = false;
      }
    });

    await _saveQueue;
    if (!mounted) return;

    setState(() {
      _savingAnswer = false;
      _savingFailed = !saved;
    });

    // Pindah hanya setelah server mengonfirmasi penyimpanan jawaban.
    // Jika pengguna sudah membuka nomor lain, jangan mengubah posisinya.
    if (saved &&
        advanceAfterSave &&
        !_submitting &&
        _currentIndex == questionIndex &&
        _currentIndex < widget.questions.length - 1) {
      setState(() => _currentIndex++);
      unawaited(_logCurrentQuestion('question_open'));
    }
  }

  bool _isQuestionAnswered(Map<String, dynamic> question) {
    final id = question['id']?.toString() ?? '';
    final answer = _answers[id];
    if (answer == null) return false;
    final type = (question['questionType'] ?? 'single_choice').toString();
    if (answer is String) return answer.trim().isNotEmpty;
    if (answer is List) return answer.isNotEmpty;
    if (answer is Map) {
      if (answer.isEmpty) return false;
      if (type == 'matching') {
        final left = question['leftItems'] as List? ??
            question['matchingLeft'] as List? ??
            const [];
        return left.isNotEmpty && answer.length == left.length;
      }
      if (type == 'true_false') {
        final statements = question['statements'] as List? ?? const [];
        return statements.isNotEmpty && answer.length == statements.length;
      }
      return true;
    }
    return answer is bool || answer is num;
  }

  int get _unansweredCount =>
      widget.questions.where((question) => !_isQuestionAnswered(question)).length;

  Future<void> _submit({required bool automatic}) async {
    if (_submitting) return;
    if (!automatic && _unansweredCount > 0) {
      final unanswered = _unansweredCount;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Masih ada $unanswered soal yang belum dijawab. Jawab semua soal sebelum mengakhiri tes.'),
        ),
      );
      return;
    }
    if (!automatic) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Kumpulkan jawaban?'),
          content: Text(
            'Jawaban terisi ${_answers.length} dari ${widget.questions.length} soal. Setelah dikumpulkan, ujian tidak dapat dilanjutkan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Periksa lagi'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Kumpulkan'),
            ),
          ],
        ),
      );
      if (confirm != true || _submitting || !mounted) return;
    }

    setState(() => _submitting = true);
    try {
      await _saveQueue;
      if (_loggedQuestionId != null) {
        await BackendService.logAttemptEvent(
          attemptId: _attemptId,
          eventType: 'question_duration',
          questionId: _loggedQuestionId,
          questionOrdinal: _loggedQuestionOrdinal,
          durationSeconds: DateTime.now()
              .difference(_questionOpenedAt)
              .inSeconds
              .clamp(0, 86400),
        );
      }
      final result = await BackendService.submitAttempt(
        attemptId: _attemptId,
        answers: _answers,
        questions: widget.questions,
        activeQuestionId: _currentQuestion['id']?.toString(),
        activeQuestionOrdinal:
            (_currentQuestion['ordinal'] as num?)?.toInt() ?? _currentIndex + 1,
      );
      await KioskService.stop();
      if (!mounted) return;
      _allowPop = true;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => SubmittedPage(
            profile: widget.profile,
            exam: widget.exam,
            result: result,
            attemptId: _attemptId,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _autoSubmitFailed = automatic;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            automatic
                ? 'Waktu ujian habis, tetapi pengiriman belum berhasil. Periksa koneksi lalu tekan Coba Kirim.'
                : 'Jawaban belum berhasil dikirim. Periksa koneksi lalu coba lagi. ($error)',
          ),
        ),
      );
    }
  }

  Future<void> _confirmExit() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text(
          'Keluar dari Ujian?',
          textAlign: TextAlign.left,
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'Apakah anda yakin ingin keluar dari aplikasi ujian?',
          textAlign: TextAlign.left,
          style: TextStyle(color: Colors.black),
        ),
        actionsAlignment: MainAxisAlignment.end,
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 20, 12),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF2E7D32),
            ),
            child: const Text(
              'TIDAK',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF2E7D32),
            ),
            child: const Text(
              'YA, KELUAR',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (leave != true || !mounted) return;

    if (widget.exam['require_kiosk'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Kiosk Mode sedang aktif. Hubungi pengawas untuk keluar.',
          ),
        ),
      );
      return;
    }

    await _saveQueue;
    try {
      await BackendService.logAttemptEvent(
        attemptId: _attemptId,
        eventType: 'exam_page_exit',
        questionId: _currentQuestion['id']?.toString(),
        questionOrdinal:
            (_currentQuestion['ordinal'] as num?)?.toInt() ?? _currentIndex + 1,
      );
    } catch (_) {
      // Kegagalan log tidak boleh menahan peserta kembali ke dashboard.
    }
    if (!mounted) return;
    // Kembali ke dashboard; jangan menutup proses aplikasi Android.
    Navigator.of(context).pop();
  }

  void _toggleQuestionNavigator() {
    if (!mounted) return;
    setState(() {
      _questionNavigatorExpanded = !_questionNavigatorExpanded;
    });
  }

  String _questionText() {
    // Field stimulus/material/passage tidak ditampilkan pada layar peserta.
    // Jika teks prompt menggabungkan bacaan dan pertanyaan dengan baris kosong,
    // tampilkan bagian pertanyaannya saja.
    final prompt = (_currentQuestion['prompt'] ?? '').toString().trim();
    final sections = prompt.split(RegExp(r'\r?\n\s*\r?\n'));
    if (sections.length > 1) {
      return sections.skip(1).join('\n\n').trim();
    }
    return prompt;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.questions.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: Center(child: Text('Soal ujian tidak tersedia.')),
      );
    }

    final questionText = _questionText();

    return PopScope<void>(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _confirmExit();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          top: true,
          bottom: false,
          child: Column(
            children: [
              _ExamHeader(
                profile: widget.profile,
                exam: widget.exam,
                remaining: _formatTime(_remainingSeconds),
                answered: _answers.length,
                total: widget.questions.length,
                onOpenNavigator: _toggleQuestionNavigator,
                onRefreshExam: _returnToFirstQuestion,
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeInOut,
                alignment: Alignment.topCenter,
                child: _questionNavigatorExpanded
                    ? Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          border: Border(
                            bottom: BorderSide(color: Color(0xFFD0D4D9)),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              padding: EdgeInsets.zero,
                              itemCount: widget.questions.length,
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 8,
                                    crossAxisSpacing: 7,
                                    mainAxisSpacing: 7,
                                    childAspectRatio: 1.08,
                                  ),
                              itemBuilder: (context, index) {
                                final questionId =
                                    widget.questions[index]['id'] as String;
                                final answered = _isQuestionAnswered(
                                  widget.questions[index],
                                );
                                final current = index == _currentIndex;

                                return InkWell(
                                  onTap: () {
                                    setState(() {
                                      _currentIndex = index;
                                      _questionNavigatorExpanded = false;
                                    });
                                    unawaited(
                                      _logCurrentQuestion('question_open'),
                                    );
                                  },
                                  borderRadius: BorderRadius.circular(6),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 120),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: current
                                          ? warnaUtama
                                          : answered
                                          ? const Color(0xFF20C653)
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: current
                                            ? warnaUtama
                                            : answered
                                            ? const Color(0xFF20C653)
                                            : const Color(0xFFD5DAE1),
                                      ),
                                    ),
                                    child: Text(
                                      '${index + 1}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: current || answered
                                            ? Colors.white
                                            : const Color(0xFF343A40),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 11),
                            Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    'Terjawab ${widget.questions.isEmpty ? 0 : (_answers.length * 100 / widget.questions.length).round()}%',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF555D67),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  SizedBox(
                                    height: 34,
                                    child: FilledButton(
                                      onPressed:
                                          _submitting ||
                                              _savingAnswer ||
                                              _remainingSeconds <= 0 ||
                                              !_canManuallySubmit
                                          ? null
                                          : () => _submit(automatic: false),
                                      style: FilledButton.styleFrom(
                                        backgroundColor: const Color(
                                          0xFF3159D8,
                                        ),
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            9,
                                          ),
                                        ),
                                      ),
                                      child: const Text(
                                        'Akhiri Tes',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox(width: double.infinity, height: 0),
              ),
              if (_autoSubmitFailed)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 7,
                  ),
                  color: const Color(0xFFFFF3E0),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Waktu habis. Jawaban tersimpan, tetapi belum terkirim karena koneksi.',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF8A4B08),
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _submitting
                            ? null
                            : () {
                                setState(() => _autoSubmitFailed = false);
                                unawaited(_submit(automatic: true));
                              },
                        child: const Text('Coba Kirim'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 15, 20, 18),
                  children: [
                    Text(
                      'Soal ${_currentIndex + 1} dari ${widget.questions.length}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF262A30),
                      ),
                    ),
                    const SizedBox(height: 15),
                    QuestionContent(
                      text: questionText,
                      imageData: _currentQuestion['imageData']?.toString(),
                      imageUrl: _currentQuestion['imageUrl']?.toString(),
                      fontSize: 16,
                      textColor: const Color(0xFF252B33),
                    ),
                    const SizedBox(height: 24),
                    QuestionAnswerInput(
                      key: ValueKey(_currentQuestion['id']?.toString() ?? _currentIndex),
                      question: _currentQuestion,
                      initialValue: _answers[_currentQuestion['id'] as String],
                      enabled: !_submitting && !_savingAnswer && _remainingSeconds > 0,
                      onChanged: (value) => _saveAnswer(
                        value,
                        advanceAfterSave: _currentQuestion['questionType'] == 'single_choice' ||
                            _currentQuestion['questionType'] == null,
                      ),
                    ),
                    if (_savingAnswer) ...[
                      const SizedBox(height: 5),
                      const Text(
                        'Menyimpan jawaban...',
                        style: TextStyle(
                          color: Color(0xFF2458C6),
                          fontSize: 11,
                        ),
                      ),
                    ],
                    if (_savingFailed) ...[
                      const SizedBox(height: 5),
                      const Text(
                        'Koneksi terganggu. Jawaban terakhir belum tersinkron ke server. Pilih kembali jawaban untuk mencoba menyimpan.',
                        style: TextStyle(color: Colors.red, fontSize: 11),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        // Bilah biru jam/baterai/Online berada di MaterialApp.builder pada
        // main.dart. Jangan dipindahkan atau diganti dari halaman ujian ini.
        bottomNavigationBar: Container(
          padding: const EdgeInsets.fromLTRB(15, 10, 15, 10),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFB9BEC6))),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 1,
                child: OutlinedButton(
                  onPressed:
                      _submitting ||
                          _currentIndex == 0 ||
                          _remainingSeconds <= 0
                      ? null
                      : () => setState(() => _currentIndex--),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF434A54),
                    side: const BorderSide(color: Color(0xFF8F969F)),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Sebelumnya',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed:
                      _submitting ||
                          _remainingSeconds <= 0 ||
                          _currentIndex >= widget.questions.length - 1
                      ? null
                      : () => setState(() => _currentIndex++),
                  style: FilledButton.styleFrom(
                    backgroundColor: warnaUtama,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFFB8C6E8),
                    disabledForegroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Berikutnya',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExamHeader extends StatelessWidget {
  const _ExamHeader({
    required this.profile,
    required this.exam,
    required this.remaining,
    required this.answered,
    required this.total,
    required this.onOpenNavigator,
    required this.onRefreshExam,
  });

  final Map<String, dynamic> profile;
  final Map<String, dynamic> exam;
  final String remaining;
  final int answered;
  final int total;
  final VoidCallback onOpenNavigator;
  final VoidCallback onRefreshExam;

  @override
  Widget build(BuildContext context) {
    final studentId =
        profile['student_number']?.toString() ??
        profile['username']?.toString() ??
        '-';
    final examTitle = exam['title']?.toString() ?? 'Ujian';

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 11),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFB7BDC5))),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Image.asset(
                'assets/avatar_default.png',
                width: 40,
                height: 40,
                fit: BoxFit.contain,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile['full_name']?.toString() ?? 'Peserta',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: Color(0xFF292D32),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$examTitle (ID: $studentId)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF5B626B),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          const Divider(height: 1, thickness: 1, color: Color(0xFFD0D4D9)),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                remaining,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF333940),
                ),
              ),
              const Spacer(),
              Text(
                '$answered/$total dijawab',
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFF5B626B),
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 11),
              IconButton(
                tooltip: 'Kembali ke soal pertama',
                onPressed: onRefreshExam,
                icon: const Icon(Icons.refresh_rounded, size: 20),
                visualDensity: VisualDensity.compact,
              ),
              OutlinedButton(
                onPressed: onOpenNavigator,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF343A40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  visualDensity: VisualDensity.compact,
                  side: const BorderSide(color: Color(0xFF9EA5AE)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                child: const Text(
                  'No. Soal',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
