import 'package:flutter/material.dart';

import '../app_theme.dart';
import 'question_content.dart';

/// Renderer jawaban untuk semua tipe soal. Nilai yang dikirim selalu dapat
/// disimpan sebagai JSON map/list/bool/string di Firestore.
class QuestionAnswerInput extends StatefulWidget {
  const QuestionAnswerInput({
    super.key,
    required this.question,
    required this.initialValue,
    required this.enabled,
    required this.onChanged,
  });

  final Map<String, dynamic> question;
  final dynamic initialValue;
  final bool enabled;
  final Future<void> Function(dynamic value) onChanged;

  @override
  State<QuestionAnswerInput> createState() => _QuestionAnswerInputState();
}

class _QuestionAnswerInputState extends State<QuestionAnswerInput> {
  late final TextEditingController _textController;
  bool _textDirty = false;
  bool _savingText = false;

  String get _type =>
      (widget.question['questionType'] ?? widget.question['type'] ?? 'single_choice')
          .toString()
          .toLowerCase();

  Map<String, dynamic> get _options =>
      Map<String, dynamic>.from(widget.question['options'] as Map? ?? const {});

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(
      text: widget.initialValue is String ? widget.initialValue as String : '',
    );
    _textController.addListener(() {
      if (!_textDirty) setState(() => _textDirty = true);
    });
  }

  @override
  void didUpdateWidget(covariant QuestionAnswerInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.question['id'] != widget.question['id']) {
      _textController.text =
          widget.initialValue is String ? widget.initialValue as String : '';
      _textDirty = false;
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _saveText() async {
    if (_savingText || !widget.enabled) return;
    setState(() => _savingText = true);
    try {
      await widget.onChanged(_textController.text.trim());
      if (mounted) setState(() => _textDirty = false);
    } finally {
      if (mounted) setState(() => _savingText = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    switch (_type) {
      case 'multiple_choice':
      case 'multiple':
      case 'complex_choice':
        return _multipleChoice();
      case 'true_false':
      case 'truefalse':
        return _trueFalse();
      case 'matching':
      case 'match':
        return _matching();
      case 'short_answer':
      case 'shortanswer':
        return _textAnswer(maxLines: 2, hint: 'Tulis jawaban singkat');
      case 'essay':
        return _textAnswer(maxLines: 8, hint: 'Tulis jawaban Anda');
      case 'single_choice':
      case 'multiple_choice_single':
      default:
        return _singleChoice();
    }
  }

  Widget _singleChoice() {
    final selected = widget.initialValue?.toString();
    final letters = _options.keys.map((key) => key.toString()).toList()..sort();
    return Column(
      children: [
        for (final letter in letters)
          _optionTile(
            letter: letter,
            text: _options[letter]?.toString() ?? '',
            selected: selected == letter,
            onTap: () => widget.onChanged(letter),
          ),
      ],
    );
  }

  Widget _multipleChoice() {
    final selected = (widget.initialValue is List)
        ? (widget.initialValue as List).map((value) => value.toString()).toSet()
        : <String>{};
    final letters = _options.keys.map((key) => key.toString()).toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Pilih semua jawaban yang benar.',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 7),
        for (final letter in letters)
          CheckboxListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            dense: true,
            value: selected.contains(letter),
            onChanged: widget.enabled
                ? (checked) {
                    final next = {...selected};
                    if (checked == true) {
                      next.add(letter);
                    } else {
                      next.remove(letter);
                    }
                    widget.onChanged(next.toList()..sort());
                  }
                : null,
            title: QuestionContent(
              text: '($letter) ${_options[letter] ?? ''}',
              fontSize: 14,
              textAlign: TextAlign.left,
            ),
            controlAffinity: ListTileControlAffinity.leading,
          ),
      ],
    );
  }

  Widget _trueFalse() {
    final statements = (widget.question['statements'] as List? ?? const []);
    if (statements.isEmpty) {
      final selected = widget.initialValue;
      return Row(
        children: [
          Expanded(child: _booleanButton('Benar', true, selected == true)),
          const SizedBox(width: 10),
          Expanded(child: _booleanButton('Salah', false, selected == false)),
        ],
      );
    }
    final current = widget.initialValue is Map
        ? Map<String, dynamic>.from(widget.initialValue as Map)
        : <String, dynamic>{};
    return Column(
      children: [
        for (var index = 0; index < statements.length; index++)
          Builder(
            builder: (context) {
              final raw = statements[index];
              final item = raw is Map
                  ? Map<String, dynamic>.from(raw)
                  : <String, dynamic>{'text': raw};
              final id = (item['id'] ?? 's${index + 1}').toString();
              final value = current[id];
              return Container(
                margin: const EdgeInsets.only(bottom: 9),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7F9FC),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    QuestionContent(
                      text: '${index + 1}. ${item['text'] ?? ''}',
                      fontSize: 13,
                      textAlign: TextAlign.left,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: _booleanButton(
                            'Benar',
                            true,
                            value == true,
                            onTap: () {
                              final next = {...current, id: true};
                              widget.onChanged(next);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _booleanButton(
                            'Salah',
                            false,
                            value == false,
                            onTap: () {
                              final next = {...current, id: false};
                              widget.onChanged(next);
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _booleanButton(
    String label,
    bool value,
    bool selected, {
    VoidCallback? onTap,
  }) {
    return OutlinedButton(
      onPressed: widget.enabled
          ? (onTap ?? () => widget.onChanged(value))
          : null,
      style: OutlinedButton.styleFrom(
        foregroundColor: selected ? warnaUtama : const Color(0xFF343A40),
        backgroundColor: selected ? const Color(0xFFE4EFFB) : Colors.white,
        side: BorderSide(
          color: selected ? warnaUtama : const Color(0xFFD5DAE1),
        ),
      ),
      child: Text(label),
    );
  }

  Widget _matching() {
    final leftItems = widget.question['leftItems'] as List? ??
        widget.question['matchingLeft'] as List? ??
        const [];
    final rightItems = widget.question['rightItems'] as List? ??
        widget.question['matchingRight'] as List? ??
        const [];
    final answers = widget.initialValue is Map
        ? Map<String, dynamic>.from(widget.initialValue as Map)
        : <String, dynamic>{};
    final rightOptions = <String, String>{
      for (var index = 0; index < rightItems.length; index++)
        _itemId(rightItems[index], 'r${index + 1}'):
            _itemText(rightItems[index]),
    };
    if (leftItems.isEmpty || rightOptions.isEmpty) {
      return const Text(
        'Format soal menjodohkan belum lengkap. Hubungi pengawas.',
        style: TextStyle(color: Colors.red, fontSize: 12),
      );
    }
    return Column(
      children: [
        for (var index = 0; index < leftItems.length; index++)
          Builder(
            builder: (context) {
              final id = _itemId(leftItems[index], 'l${index + 1}');
              final current = answers[id]?.toString();
              return Container(
                margin: const EdgeInsets.only(bottom: 9),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7F9FC),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${index + 1}. ${_itemText(leftItems[index])}',
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      initialValue: rightOptions.containsKey(current) ? current : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Pasangan jawaban',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: rightOptions.entries
                          .map(
                            (entry) => DropdownMenuItem<String>(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                          )
                          .toList(),
                      onChanged: widget.enabled
                          ? (value) {
                              if (value == null) return;
                              widget.onChanged({...answers, id: value});
                            }
                          : null,
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  String _itemId(dynamic item, String fallback) {
    if (item is Map) return (item['id'] ?? fallback).toString();
    return fallback;
  }

  String _itemText(dynamic item) {
    if (item is Map) return (item['text'] ?? item['label'] ?? '').toString();
    return item.toString();
  }

  Widget _textAnswer({required int maxLines, required String hint}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _textController,
          enabled: widget.enabled,
          minLines: maxLines == 2 ? 1 : 5,
          maxLines: maxLines,
          decoration: InputDecoration(
            hintText: hint,
            border: const OutlineInputBorder(),
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: widget.enabled && (_textDirty || widget.initialValue == null)
                ? _saveText
                : null,
            icon: _savingText
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_outlined),
            label: Text(_savingText ? 'Menyimpan...' : 'Simpan jawaban'),
          ),
        ),
      ],
    );
  }

  Widget _optionTile({
    required String letter,
    required String text,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: widget.enabled ? onTap : null,
      borderRadius: BorderRadius.circular(11),
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 9),
        padding: const EdgeInsets.fromLTRB(13, 12, 13, 13),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFE4F4E8) : Colors.white,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected
                ? const Color(0xFF5DB47C)
                : const Color(0xFFB8BEC6),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 29,
              child: Text(
                '($letter)',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? const Color(0xFF267344)
                      : const Color(0xFF30343A),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: QuestionContent(
                text: text,
                fontSize: 14,
                textColor: selected
                    ? const Color(0xFF267344)
                    : const Color(0xFF30343A),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
