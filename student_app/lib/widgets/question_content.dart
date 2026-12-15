import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

/// Merender teks soal dengan format tebal selektif, LaTeX, dan gambar.
/// Penanda yang didukung: **tebal**, $...$ / \\(...\\), serta $$...$$ / \\[...\\].
class QuestionContent extends StatelessWidget {
  const QuestionContent({
    super.key,
    required this.text,
    this.imageData,
    this.imageUrl,
    this.fontSize = 16,
    this.textColor = const Color(0xFF252B33),
    this.textAlign = TextAlign.justify,
  });

  final String text;
  final String? imageData;
  final String? imageUrl;
  final double fontSize;
  final Color textColor;
  final TextAlign textAlign;

  static final RegExp _tokens = RegExp(
    r'(\\\[[\s\S]*?\\\]|\\\([\s\S]*?\\\)|\$\$[\s\S]*?\$\$|\$[^$\n]+\$|\*\*[^*]+\*\*)',
  );

  List<InlineSpan> _spans(BuildContext context) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _tokens.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final token = match.group(0) ?? '';
      if (token.startsWith('**') && token.endsWith('**')) {
        spans.add(TextSpan(
          text: token.substring(2, token.length - 2),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ));
      } else {
        final display = token.startsWith(r'\[') || token.startsWith(r'$$');
        final expression = display
            ? token.substring(2, token.length - 2)
            : token.startsWith(r'\(')
                ? token.substring(2, token.length - 2)
                : token.substring(1, token.length - 1);
        Widget equation;
        try {
          equation = Math.tex(
            expression,
            mathStyle: display ? MathStyle.display : MathStyle.text,
            textStyle: TextStyle(fontSize: display ? fontSize : fontSize * 0.98, color: textColor),
          );
        } catch (_) {
          equation = Text(expression, style: TextStyle(fontSize: fontSize, color: textColor));
        }
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: display ? 5 : 0),
            child: equation,
          ),
        ));
      }
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    if (spans.isEmpty) spans.add(const TextSpan(text: ''));
    return spans;
  }

  Widget? _questionImage() {
    final raw = imageData?.trim();
    if (raw != null && raw.isNotEmpty) {
      try {
        final encoded = raw.startsWith('data:') && raw.contains(',')
            ? raw.substring(raw.indexOf(',') + 1)
            : raw;
        final bytes = base64Decode(encoded);
        return Image.memory(bytes, fit: BoxFit.contain);
      } catch (_) {
        return null;
      }
    }
    final url = imageUrl?.trim();
    if (url != null && (url.startsWith('https://') || url.startsWith('http://'))) {
      return Image.network(url, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Text('Gambar soal tidak dapat dimuat.'));
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final image = _questionImage();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(style: TextStyle(fontSize: fontSize, height: 1.52, color: textColor, fontWeight: FontWeight.w400), children: _spans(context)),
          textAlign: textAlign,
        ),
        if (image != null) ...[
          const SizedBox(height: 14),
          Center(child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 300, maxWidth: 520), child: image)),
        ],
      ],
    );
  }
}
