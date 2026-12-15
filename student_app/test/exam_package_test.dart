import 'package:flutter_test/flutter_test.dart';
import 'package:versatile_cbt/models/exam_package.dart';

void main() {
  final validPackage = <String, dynamic>{
    'format': 'versatile-cbt-exam',
    'version': 1,
    'examId': 'ujian-01',
    'title': 'Ujian Contoh',
    'subject': 'Informatika',
    'className': 'XI',
    'durationMinutes': 60,
    'instructions': 'Pilih satu jawaban.',
    'createdAt': '2026-11-26T08:00:00+07:00',
    'questions': [
      {
        'id': 'q001',
        'prompt': 'Apa kepanjangan CPU?',
        'choices': {
          'A': 'Central Processing Unit',
          'B': 'Pilihan B',
          'C': 'Pilihan C',
          'D': 'Pilihan D',
          'E': 'Pilihan E',
        },
      },
    ],
  };

  test('membaca paket ujian yang valid', () {
    final exam = ExamPackage.fromJson(validPackage);
    expect(exam.title, 'Ujian Contoh');
    expect(exam.questions.length, 1);
    expect(exam.questions.first.choices['A'], 'Central Processing Unit');
  });


  test('membaca materi dan bobot tambahan pada soal', () {
    final packageWithMetadata = Map<String, dynamic>.from(validPackage);
    final questions = List<Map<String, dynamic>>.from(
      (validPackage['questions'] as List).cast<Map<String, dynamic>>(),
    );
    questions[0] = {
      ...questions[0],
      'topic': 'Dasar Komputer',
      'weight': 2,
    };
    packageWithMetadata['questions'] = questions;

    final exam = ExamPackage.fromJson(packageWithMetadata);
    expect(exam.questions.first.topic, 'Dasar Komputer');
    expect(exam.questions.first.weight, 2);
  });

  test('menolak JSON sumber yang belum dikonversi admin', () {
    expect(
      () => ExamPackage.fromJson({
        'judul': 'Bank soal sumber',
        'soal': [],
      }),
      throwsA(isA<FormatException>()),
    );
  });


  test('tetap mengabaikan metadata tambahan yang tidak digunakan', () {
    final compatiblePackage = Map<String, dynamic>.from(validPackage)
      ..['legacyMetadata'] = {'source': 'generic'};
    expect(ExamPackage.fromJson(compatiblePackage).title, 'Ujian Contoh');
  });

  test('menolak paket yang membawa kunci jawaban', () {
    final packageWithKey = Map<String, dynamic>.from(validPackage)
      ..['answers'] = {'q001': 'A'};
    expect(
      () => ExamPackage.fromJson(packageWithKey),
      throwsA(isA<FormatException>()),
    );
  });
}
