import 'dart:convert';

class ExamQuestion {
  const ExamQuestion({
    required this.id,
    required this.prompt,
    required this.choices,
    this.topic = '',
    this.weight = 1,
  });

  final String id;
  final String prompt;
  final Map<String, String> choices;
  final String topic;
  final int weight;

  factory ExamQuestion.fromJson(Map<String, dynamic> json) {
    final rawChoices = json['choices'];
    if (rawChoices is! Map) {
      throw const FormatException('Pilihan jawaban tidak valid.');
    }

    final choices = <String, String>{};
    for (final letter in const ['A', 'B', 'C', 'D', 'E']) {
      final value = rawChoices[letter];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Pilihan $letter belum tersedia.');
      }
      choices[letter] = value;
    }

    final id = json['id'];
    final prompt = json['prompt'];
    final topic = json['topic'];
    final rawWeight = json['weight'];
    final weight = rawWeight is int ? rawWeight : 1;
    if (id is! String || id.isEmpty || prompt is! String || prompt.trim().isEmpty) {
      throw const FormatException('Identitas atau teks soal tidak valid.');
    }
    if (topic != null && topic is! String) {
      throw const FormatException('Materi soal tidak valid.');
    }
    if (weight <= 0) {
      throw const FormatException('Bobot soal harus lebih besar dari nol.');
    }

    return ExamQuestion(
      id: id,
      prompt: prompt,
      choices: choices,
      topic: topic is String ? topic : '',
      weight: weight,
    );
  }
}

class ExamPackage {
  const ExamPackage({
    required this.examId,
    required this.title,
    required this.subject,
    required this.className,
    required this.durationMinutes,
    required this.instructions,
    required this.questions,
    required this.createdAt,
  });

  final String examId;
  final String title;
  final String subject;
  final String className;
  final int durationMinutes;
  final String instructions;
  final List<ExamQuestion> questions;
  final String createdAt;

  factory ExamPackage.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('soal') && json.containsKey('judul')) {
      throw const FormatException(
        'JSON sumber harus dikonversi melalui Panel Admin > Impor JSON. Impor hanya Paket Soal Siswa ke ponsel.',
      );
    }
    if (json['format'] != 'versatile-cbt-exam' || json['version'] != 1) {
      throw const FormatException('Format paket ujian tidak didukung.');
    }
    // Kunci jawaban tidak boleh ikut masuk ke paket yang diimpor siswa.
    if (json.containsKey('answerKey') || json.containsKey('answers')) {
      throw const FormatException(
        'Paket berisi data jawaban yang seharusnya hanya disimpan admin.',
      );
    }

    final examId = json['examId'];
    final title = json['title'];
    final subject = json['subject'];
    final className = json['className'];
    final duration = json['durationMinutes'];
    final rawQuestions = json['questions'];

    if (examId is! String || examId.isEmpty ||
        title is! String || title.trim().isEmpty ||
        subject is! String || subject.trim().isEmpty ||
        className is! String || className.trim().isEmpty ||
        duration is! int || duration <= 0 ||
        rawQuestions is! List || rawQuestions.isEmpty) {
      throw const FormatException('Informasi ujian tidak lengkap.');
    }

    final questions = rawQuestions
        .map((item) {
          if (item is! Map<String, dynamic>) {
            throw const FormatException('Data salah satu soal tidak valid.');
          }
          return ExamQuestion.fromJson(item);
        })
        .toList(growable: false);

    final uniqueIds = questions.map((question) => question.id).toSet();
    if (uniqueIds.length != questions.length) {
      throw const FormatException('Ada ID soal yang duplikat.');
    }

    return ExamPackage(
      examId: examId,
      title: title,
      subject: subject,
      className: className,
      durationMinutes: duration,
      instructions: (json['instructions'] as String?) ?? '',
      questions: questions,
      createdAt: (json['createdAt'] as String?) ?? '',
    );
  }

  factory ExamPackage.fromDatabaseJson(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Data ujian tersimpan tidak valid.');
    }
    return ExamPackage.fromJson(decoded);
  }
}
