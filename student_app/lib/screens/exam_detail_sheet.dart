import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_theme.dart';

class ExamDetailSheet extends StatefulWidget {
  const ExamDetailSheet({
    super.key,
    required this.exam,
    required this.onStart,
    required this.kioskEnabled,
    required this.alreadyAttempted,
    this.scrollController,
  });

  final Map<String, dynamic> exam;
  final Future<void> Function(String? password) onStart;
  final bool kioskEnabled;
  final bool alreadyAttempted;
  final ScrollController? scrollController;

  @override
  State<ExamDetailSheet> createState() => _ExamDetailSheetState();
}

class _ExamDetailSheetState extends State<ExamDetailSheet> {
  final _passwordController = TextEditingController();
  bool _busy = false;
  String? _error;

  DateTime get _startsAt => DateTime.parse(widget.exam['starts_at'] as String).toLocal();
  DateTime get _endsAt => DateTime.parse(widget.exam['ends_at'] as String).toLocal();
  bool get _hasPassword => widget.exam['requires_password'] == true;
  bool get _isOpen {
    final now = DateTime.now();
    return !now.isBefore(_startsAt) && !now.isAfter(_endsAt);
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_hasPassword && _passwordController.text.isEmpty) {
      setState(() => _error = 'Masukkan password ujian.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onStart(_hasPassword ? _passwordController.text : null);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final exam = widget.exam;
    final dateFormat = DateFormat('dd MMM yyyy, HH:mm', 'id_ID');
    final canStart = _isOpen && (!widget.alreadyAttempted || exam['allow_retake'] == true);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              controller: widget.scrollController,
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(exam['title'] as String? ?? 'Detail Ujian', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                      IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                    ],
                  ),
                  Text(exam['subject'] as String? ?? '', style: const TextStyle(color: Colors.black54)),
                  Text('Pembuat soal: ${exam['created_by_name'] ?? 'Guru/Admin'}', style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  if (exam['use_irt'] == true)
                    const Text('Sistem penilaian: IRT Rasch 1PL', style: TextStyle(color: Colors.black54, fontSize: 12)),
                  const SizedBox(height: 16),
                  Text(exam['instructions'] as String? ?? 'Pilih jawaban yang benar.', style: const TextStyle(height: 1.5)),
                  const SizedBox(height: 20),
                  _detailRow('ID Ujian', (exam['id'] as String).substring(0, 8).toUpperCase()),
                  _detailRow('Jumlah soal', '${exam['question_count'] ?? '-'} butir'),
                  _detailRow('Durasi', '${exam['duration_minutes']} menit'),
                  _detailRow('Minimal mengerjakan', '${exam['minimum_duration_minutes'] ?? 70} menit'),
                  _detailRow('Bisa mengulang', exam['allow_retake'] == true ? 'Ya (${exam['max_attempts'] == 0 ? 'tanpa batas' : '${exam['max_attempts']} kali'})' : 'Tidak'),
                  _detailRow('Mulai', dateFormat.format(_startsAt)),
                  _detailRow('Berakhir', dateFormat.format(_endsAt)),
                  _detailRow('Kiosk Mode', exam['require_kiosk'] == true ? 'Wajib' : 'Tidak diwajibkan'),
                  if (exam['require_kiosk'] == true && !widget.kioskEnabled)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text('Aktifkan preferensi Kiosk Mode pada tab Profil sebelum mengikuti ujian ini.', style: TextStyle(color: Colors.red, fontSize: 12)),
                    ),
                  const SizedBox(height: 16),
                  const Text('Pastikan koneksi internet stabil selama mengerjakan tes.', style: TextStyle(color: Color(0xFF9A7930), fontSize: 12)),
                  if (_hasPassword) ...[
                    const SizedBox(height: 24),
                    const Text('Password Tes', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 5),
                    const Text('Password ini merupakan pemeriksaan dasar pada edisi Firebase Spark.', style: TextStyle(fontSize: 10, color: Colors.black54)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _passwordController,
                      obscureText: true,
                      decoration: const InputDecoration(hintText: 'Masukkan password Tes', prefixIcon: Icon(Icons.lock_outline)),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  ],
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      onPressed: _busy || !canStart || (exam['require_kiosk'] == true && !widget.kioskEnabled) ? null : _start,
                      style: FilledButton.styleFrom(backgroundColor: warnaUtama, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      child: _busy ? const CircularProgressIndicator(color: Colors.white) : Text(_isOpen ? 'Mulai Tes' : 'Jadwal belum tersedia'),
                    ),
                  ),
                  if (!_isOpen) ...[
                    const SizedBox(height: 8),
                    Text(DateTime.now().isBefore(_startsAt) ? 'Ujian belum dimulai.' : 'Waktu ujian sudah berakhir.', style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  ],
                  if (widget.alreadyAttempted && exam['allow_retake'] != true) ...[
                    const SizedBox(height: 8),
                    const Text('Anda sudah menyelesaikan percobaan untuk ujian ini.', style: TextStyle(color: Colors.black54, fontSize: 12)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(color: Colors.black54))),
          const SizedBox(width: 12),
          Flexible(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}
