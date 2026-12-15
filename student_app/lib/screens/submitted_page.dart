import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../widgets/question_content.dart';
import 'dashboard_page.dart';

class SubmittedPage extends StatelessWidget {
  const SubmittedPage({
    super.key,
    required this.profile,
    required this.exam,
    required this.result,
    required this.attemptId,
  });

  final Map<String, dynamic> profile;
  final Map<String, dynamic> exam;
  final Map<String, dynamic> result;
  final String attemptId;

  @override
  Widget build(BuildContext context) {
    if (result['show_score'] != true && result['show_answer_summary'] != true) {
      return _buildPage(context, result);
    }
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('attemptStudentResults')
          .doc(attemptId)
          .snapshots(),
      builder: (context, snapshot) {
        final stored = snapshot.data?.data() ?? const <String, dynamic>{};
        final liveResult = Map<String, dynamic>.from(result);
        if (liveResult['show_score'] == true) {
          liveResult['score'] = stored['score'] ?? liveResult['score'];
          liveResult['max_score'] =
              stored['maxScore'] ?? liveResult['max_score'];
          liveResult['correct_count'] =
              stored['correctCount'] ?? liveResult['correct_count'];
          liveResult['total_questions'] =
              stored['totalQuestions'] ?? liveResult['total_questions'];
          liveResult['score_pending'] = liveResult['score'] == null;
        }
        if (liveResult['show_answer_summary'] == true &&
            stored['answerSummary'] is List) {
          liveResult['answer_summary'] = stored['answerSummary'];
        }
        return _buildPage(context, liveResult);
      },
    );
  }

  String _answerLabel(dynamic value) {
    if (value == null) return 'Belum dijawab';
    if (value is bool) return value ? 'Benar' : 'Salah';
    if (value is String) return value.isEmpty ? 'Belum dijawab' : value;
    return value.toString();
  }

  Widget _buildPage(BuildContext context, Map<String, dynamic> visibleResult) {
    final result = visibleResult;
    final showScore = result['show_score'] == true;
    final score = result['score'];
    final maxScore = result['max_score'];
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFFE1E4E8))),
              ),
              child: Row(
                children: [
                  Image.asset(
                    'assets/avatar_default.png',
                    width: 42,
                    height: 42,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      profile['full_name'] as String? ?? 'Peserta',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(
                        builder: (_) => DashboardPage(profile: profile),
                      ),
                      (_) => false,
                    ),
                    icon: const Icon(Icons.logout, color: Colors.redAccent),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
                children: [
                  Text(
                    result['force_ended'] == true
                        ? 'Ujian dihentikan administrator'
                        : 'Jawaban telah dikumpulkan',
                    style: const TextStyle(
                      color: warnaUtama,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    exam['title'] as String? ?? 'Ujian',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    exam['subject'] as String? ?? '',
                    style: const TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    result['force_ended'] == true
                        ? 'Sesi ujian ini telah dihentikan oleh administrator. Hubungi pengawas atau guru untuk informasi lebih lanjut.'
                        : 'Terima kasih. Jawaban ujian Anda telah berhasil dikirim.',
                    style: const TextStyle(height: 1.6, color: Colors.black87),
                  ),
                  if (showScore) ...[
                    const SizedBox(height: 24),
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF3FF),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Nilai Anda',
                            style: TextStyle(color: Color(0xFF3C536F)),
                          ),
                          const SizedBox(height: 8),
                          if (score == null)
                            const Text(
                              'Jawaban sudah diterima. Nilai akan muncul setelah guru melakukan penilaian.',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: Color(0xFF3C536F),
                              ),
                            )
                          else
                            Text(
                              '$score / $maxScore',
                              style: const TextStyle(
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                color: warnaUtama,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (result['show_answer_summary'] == true &&
                      (result['answer_summary'] as List? ?? const [])
                          .isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Text(
                      'Ringkasan jawaban',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ...(result['answer_summary'] as List).map((raw) {
                      final item = Map<String, dynamic>.from(raw as Map);
                      final selected = item['selectedOption']?.toString();
                      final correct = item['correctOption']?.toString();
                      final options = Map<String, dynamic>.from(
                        item['options'] as Map? ?? const {},
                      );
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF7F9FC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Soal ${item['ordinal'] ?? '-'}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 6),
                            QuestionContent(
                              text: item['prompt']?.toString() ?? '',
                              imageData: item['imageData']?.toString(),
                              imageUrl: item['imageUrl']?.toString(),
                              fontSize: 13,
                              textAlign: TextAlign.left,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Jawaban Anda: ${_answerLabel(item['selectedAnswer'] ?? item['selectedOption'])}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF2458A6),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (result['show_answer_key'] == true)
                              Text(
                                'Kunci: ${_answerLabel(item['correctOption'] ?? item['correctOptions'] ?? item['correctAnswers'] ?? item['correctPairs'])}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF27834A),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (item['questionType'] == null ||
                                item['questionType'] == 'single_choice' ||
                                item['questionType'] == 'multiple_choice') ...[
                              const SizedBox(height: 8),
                              ...['A', 'B', 'C', 'D', 'E'].map((letter) {
                              final isSelected = selected == letter;
                              final isCorrect = correct == letter;
                              return Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 4),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? const Color(0xFFE4EFFB)
                                      : isCorrect
                                      ? const Color(0xFFE7F4EA)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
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
                                    if (isSelected)
                                      const Text(
                                        'Jawaban peserta',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF2458A6),
                                        ),
                                      ),
                                    if (isCorrect &&
                                        result['show_answer_key'] == true)
                                      const Text(
                                        'Kunci',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF27834A),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                              }),
                            ],
                            if (item['explanation']
                                    ?.toString()
                                    .trim()
                                    .isNotEmpty ==
                                true) ...[
                              const SizedBox(height: 5),
                              Text(
                                'Pembahasan: ${item['explanation']}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.black54,
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(
                      builder: (_) => DashboardPage(profile: profile),
                    ),
                    (_) => false,
                  ),
                  style: FilledButton.styleFrom(backgroundColor: warnaUtama),
                  child: const Text('Kembali ke Dashboard'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
