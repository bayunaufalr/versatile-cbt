"""Impor/ekspor bank soal Versatile CBT: JSON, DOCX, dan PDF.

Format teks dokumen yang didukung:
Judul: ... / Mata Pelajaran: ... / Kelas: ... / Petunjuk: ...
1. Teks pertanyaan
A. Pilihan A ... E. Pilihan E
Kunci: C
Pembahasan: ...
Penanda **tebal** dan rumus LaTeX seperti $x^2$, \\(\\frac{a}{b}\\), atau $$\\sqrt{x}$$ dipertahankan sebagai teks.
"""
from __future__ import annotations

import base64
import io
import json
import re
from typing import Any

LETTERS = ("A", "B", "C", "D", "E")


def _first(data: dict[str, Any], *names: str, default: Any = None) -> Any:
    for name in names:
        if name in data and data[name] is not None:
            return data[name]
    return default


def normalize_exam(data: dict[str, Any]) -> dict[str, Any]:
    """Normalisasi bank soal multi-tipe. Format lama tetap dibaca sebagai pilihan ganda."""
    if not isinstance(data, dict):
        raise ValueError("Akar JSON harus berupa object.")

    title = _first(data, "title", "judul", "exam_title", "nama_ujian", default="Ujian tanpa judul")
    subject = _first(data, "subject", "mata_pelajaran", "mapel", default="Umum")
    class_name = _first(data, "className", "grade", "kelas", default="Semua kelas")
    instructions = _first(data, "instructions", "petunjuk", default="Kerjakan semua soal.")
    raw_questions = _first(data, "questions", "soal")
    if not isinstance(raw_questions, list) or not raw_questions:
        raise ValueError("JSON tidak berisi daftar questions/soal.")

    aliases = {
        "pg": "single_choice", "multiple_choice_single": "single_choice",
        "pilihan_ganda": "single_choice", "pilihan ganda": "single_choice",
        "pilihan_ganda_kompleks": "multiple_choice", "pilihan ganda kompleks": "multiple_choice",
        "pg_kompleks": "multiple_choice", "complex_choice": "multiple_choice",
        "benar_salah": "true_false", "benar/salah": "true_false",
        "menjodohkan": "matching", "jodohkan": "matching",
        "isian": "short_answer", "isian_singkat": "short_answer",
        "essay": "essay", "uraian": "essay",
    }
    supported_types = {"single_choice", "multiple_choice", "true_false", "matching", "short_answer", "essay"}
    questions: list[dict[str, Any]] = []
    answer_keys: list[dict[str, Any]] = []

    for index, item in enumerate(raw_questions, start=1):
        if not isinstance(item, dict):
            raise ValueError(f"Soal nomor {index} bukan object JSON.")
        prompt = _first(item, "prompt", "question", "pertanyaan", "teks_soal")
        if not isinstance(prompt, str) or not prompt.strip():
            raise ValueError(f"Teks soal nomor {index} kosong.")

        raw_type = str(_first(item, "question_type", "questionType", "type", "jenis", default="single_choice")).strip().lower()
        question_type = aliases.get(raw_type, raw_type)
        if question_type not in supported_types:
            raise ValueError(f"Jenis soal nomor {index} tidak didukung: {raw_type}.")

        grading_mode = str(_first(item, "grading_mode", "gradingMode", "scoring_mode", default="partial")).lower()
        grading_aliases = {"strict": "all_or_nothing", "all": "all_or_nothing", "semua_benar": "all_or_nothing", "poin": "partial", "parsial": "partial"}
        grading_mode = grading_aliases.get(grading_mode, grading_mode)
        if grading_mode not in {"partial", "all_or_nothing"}:
            raise ValueError(f"Mode penilaian soal nomor {index} harus partial atau all_or_nothing.")

        points = _first(item, "points", "bobot", "score", default=1)
        try:
            points = float(points)
        except (TypeError, ValueError):
            points = 1.0
        if points <= 0:
            points = 1.0

        question: dict[str, Any] = {
            "ordinal": index,
            "topic": str(_first(item, "topic", "materi", "topik", default="") or ""),
            "prompt": prompt.strip(),
            "question_type": question_type,
            "grading_mode": grading_mode,
            "points": points,
        }
        key: dict[str, Any] = {"ordinal": index, "question_type": question_type}

        if question_type in {"single_choice", "multiple_choice"}:
            raw_options = _first(item, "choices", "options", "pilihan", "opsi")
            if isinstance(raw_options, list):
                options: dict[str, str] = {}
                for option in raw_options:
                    if isinstance(option, dict):
                        code = _first(option, "code", "kode", "label", "key")
                        text = _first(option, "text", "teks", "value")
                        if code is not None and text is not None:
                            options[str(code).strip().upper()] = str(text).strip()
            elif isinstance(raw_options, dict):
                options = {str(k).strip().upper(): str(v).strip() for k, v in raw_options.items()}
            else:
                raise ValueError(f"Pilihan soal nomor {index} tidak valid.")
            if len(options) < 2 or any(not value for value in options.values()):
                raise ValueError(f"Soal nomor {index} harus memiliki minimal dua pilihan berisi.")
            if question_type == "single_choice":
                correct = _first(item, "correct_answer", "correctAnswer", "correctOption", "kunci", "answer", "jawaban_benar")
                if not isinstance(correct, str) or correct.strip().upper() not in options:
                    raise ValueError(f"Kunci pilihan ganda soal nomor {index} tidak valid.")
                key["correct_option"] = correct.strip().upper()
            else:
                correct_values = _first(item, "correct_options", "correctOptions", "correct_answers", "kunci", "answers")
                if isinstance(correct_values, str):
                    correct_values = [part.strip().upper() for part in re.split(r"[,;]", correct_values) if part.strip()]
                if not isinstance(correct_values, list):
                    raise ValueError(f"Kunci pilihan ganda kompleks nomor {index} harus berupa daftar.")
                correct_values = sorted({str(v).strip().upper() for v in correct_values})
                if not correct_values or not set(correct_values).issubset(options):
                    raise ValueError(f"Kunci pilihan ganda kompleks nomor {index} tidak valid.")
                key["correct_options"] = correct_values
            question["options"] = options

        elif question_type == "true_false":
            statements = _first(item, "statements", "pernyataan", default=None)
            if isinstance(statements, list) and statements:
                normalized_statements = []
                correct_answers = _first(item, "correct_answers", "correctAnswers", "answers", "kunci", default={})
                if not isinstance(correct_answers, dict):
                    raise ValueError(f"Kunci benar/salah nomor {index} harus berupa object.")
                for statement_index, statement in enumerate(statements, 1):
                    if isinstance(statement, dict):
                        sid = str(statement.get("id", f"s{statement_index}"))
                        text = str(statement.get("text", statement.get("prompt", ""))).strip()
                    else:
                        sid, text = f"s{statement_index}", str(statement).strip()
                    if not text or sid not in correct_answers or not isinstance(correct_answers[sid], bool):
                        raise ValueError(f"Pernyataan benar/salah nomor {index} belum memiliki teks dan kunci boolean.")
                    normalized_statements.append({"id": sid, "text": text})
                question["statements"] = normalized_statements
                key["correct_answers"] = {str(k): bool(v) for k, v in correct_answers.items()}
            else:
                correct_answer = _first(item, "correct_answer", "correctAnswer", "answer", "kunci")
                if isinstance(correct_answer, str):
                    if correct_answer.lower() in {"true", "benar", "1"}:
                        correct_answer = True
                    elif correct_answer.lower() in {"false", "salah", "0"}:
                        correct_answer = False
                if not isinstance(correct_answer, bool):
                    raise ValueError(f"Soal benar/salah nomor {index} harus memiliki kunci true/false.")
                key["correct_answers"] = {"answer": correct_answer}

        elif question_type == "matching":
            left_items = _first(item, "left_items", "leftItems", "matching_left", "premises")
            right_items = _first(item, "right_items", "rightItems", "matching_right", "responses")
            correct_pairs = _first(item, "correct_pairs", "correctPairs", "pairs", "kunci")
            if not isinstance(left_items, list) or not left_items or not isinstance(right_items, list) or not right_items:
                raise ValueError(f"Soal menjodohkan nomor {index} harus memiliki left_items dan right_items.")
            if not isinstance(correct_pairs, dict) or not correct_pairs:
                raise ValueError(f"Soal menjodohkan nomor {index} harus memiliki correct_pairs object.")
            question["left_items"] = left_items
            question["right_items"] = right_items
            key["correct_pairs"] = {str(k): str(v) for k, v in correct_pairs.items()}

        else:
            # Isian singkat dan essay selalu masuk antrean koreksi manual guru/admin.
            key["manual_grading"] = True
            accepted = _first(item, "accepted_answers", "acceptedAnswers", default=[])
            if accepted:
                question["accepted_answers"] = [str(value) for value in accepted]

        explanation = _first(item, "explanation", "pembahasan", "explanation_text", default="")
        key["explanation"] = str(explanation or "")
        raw_difficulty = _first(item, "difficulty", "irt_difficulty", default=None)
        if raw_difficulty is not None:
            try:
                difficulty = float(raw_difficulty)
            except (TypeError, ValueError) as exc:
                raise ValueError(
                    f"Parameter difficulty soal nomor {index} harus berupa angka."
                ) from exc
            question["difficulty"] = difficulty

        image_data = _first(item, "imageData", "image_data")
        image_url = _first(item, "imageUrl", "image_url")
        if isinstance(image_data, str) and image_data.strip():
            encoded_image = image_data.strip()
            if len(encoded_image) > 400_000:
                raise ValueError(f"Gambar pada soal nomor {index} terlalu besar. Maksimal 400 KB.")
            question["imageData"] = encoded_image
        if isinstance(image_url, str) and image_url.strip():
            question["imageUrl"] = image_url.strip()
        questions.append(question)
        answer_keys.append(key)

    use_irt = bool(_first(data, "use_irt", "useIRT", "irt_enabled", default=False))
    if use_irt:
        for question in questions:
            if question["question_type"] in {"short_answer", "essay"}:
                raise ValueError("IRT Rasch 1PL tidak dapat digunakan bersama isian singkat/essay yang dinilai manual.")
            if question["question_type"] != "single_choice" and question["grading_mode"] != "all_or_nothing":
                raise ValueError("IRT Rasch 1PL mensyaratkan penilaian semua-benar untuk soal kompleks/benar-salah/menjodohkan.")
            if not isinstance(question.get("difficulty"), (int, float)):
                raise ValueError(
                    f"Soal nomor {question['ordinal']} harus memiliki parameter difficulty Rasch yang sudah dikalibrasi."
                )

    return {
        "title": str(title).strip(),
        "subject": str(subject).strip(),
        "class_name": str(class_name).strip(),
        "instructions": str(instructions or "").strip(),
        "use_irt": use_irt,
        "irt_model": "rasch_1pl",
        "questions": questions,
        "answer_keys": answer_keys,
    }

def _docx_paragraphs(content: bytes) -> list[str]:
    try:
        from docx import Document
    except ImportError as exc:
        raise RuntimeError("Konversi DOCX membutuhkan python-docx. Instal dependensi admin_panel/requirements.txt.") from exc
    document = Document(io.BytesIO(content))
    lines: list[str] = []
    image_rel_key = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}embed"
    for paragraph in document.paragraphs:
        pieces = []
        for run in paragraph.runs:
            part = run.text
            if run.bold and part.strip():
                part = f"**{part}**"
            pieces.append(part)
        text = "".join(pieces).strip()
        if text:
            lines.append(text)
        # Gambar pada paragraf Word ditempelkan ke pertanyaan terakhir yang
        # dibaca oleh parser (marker berisi data gambar, bukan URL sementara).
        for drawing in paragraph._p.xpath('.//a:blip'):
            relationship_id = drawing.get(image_rel_key)
            image_part = paragraph.part.related_parts.get(relationship_id)
            if image_part is None:
                continue
            mime = getattr(image_part, "content_type", "image/png") or "image/png"
            encoded = base64.b64encode(image_part.blob).decode("ascii")
            lines.append(f"__VERSATILE_IMAGE__data:{mime};base64,{encoded}")
    return lines


def parse_exam_text(text: str) -> dict[str, Any]:
    """Membaca template soal sederhana dari teks DOCX atau PDF."""
    metadata: dict[str, str] = {}
    questions: list[dict[str, Any]] = []
    current: dict[str, Any] | None = None
    active_field: str | None = None

    def finish_current() -> None:
        nonlocal current
        if current is not None:
            questions.append(current)
            current = None

    for raw_line in text.replace("\r", "\n").splitlines():
        line = raw_line.strip()
        if not line:
            continue
        image_markers = ("__VERSATILE_IMAGE__", "__VERSATILE_IMAGE__")
        image_marker = next((marker for marker in image_markers if line.startswith(marker)), None)
        if image_marker:
            if current is not None:
                current["imageData"] = line[len(image_marker):]
            continue
        meta = re.match(r"^(judul|mata\s*pelajaran|mapel|kelas|petunjuk)\s*:\s*(.*)$", line, re.I)
        if meta and current is None:
            key = re.sub(r"\s+", " ", meta.group(1).lower())
            key = {"mapel": "mata pelajaran", "mata pelajaran": "mata pelajaran"}.get(key, key)
            metadata[key] = meta.group(2).strip()
            continue
        qmatch = re.match(r"^(?:soal\s*)?(\d{1,3})[.)]\s*(.*)$", line, re.I)
        if qmatch:
            finish_current()
            current = {"prompt": qmatch.group(2).strip(), "options": {}, "correct_answer": "", "explanation": ""}
            active_field = "prompt"
            continue
        if current is None:
            continue
        option = re.match(r"^([A-E])[.)]\s*(.*)$", line, re.I)
        if option:
            letter = option.group(1).upper()
            current["options"][letter] = option.group(2).strip()
            active_field = f"option_{letter}"
            continue
        key = re.match(r"^(?:kunci|jawaban\s*benar)\s*:\s*([A-E])\b", line, re.I)
        if key:
            current["correct_answer"] = key.group(1).upper()
            active_field = "key"
            continue
        explanation = re.match(r"^(?:pembahasan|penjelasan)\s*:\s*(.*)$", line, re.I)
        if explanation:
            current["explanation"] = explanation.group(1).strip()
            active_field = "explanation"
            continue
        if line.lower().startswith("topik:"):
            current["topic"] = line.split(":", 1)[1].strip()
            active_field = "topic"
        elif active_field == "prompt":
            current["prompt"] = (current["prompt"] + "\n" + line).strip()
        elif active_field and active_field.startswith("option_"):
            letter = active_field[-1]
            current["options"][letter] = (current["options"].get(letter, "") + "\n" + line).strip()
        elif active_field == "explanation":
            current["explanation"] = (current.get("explanation", "") + "\n" + line).strip()
    finish_current()

    if not questions:
        raise ValueError("Tidak ditemukan soal. Gunakan format: 1. Pertanyaan, A-E, Kunci: C, Pembahasan: ...")
    for index, question in enumerate(questions, 1):
        missing = [letter for letter in LETTERS if not question["options"].get(letter)]
        if missing:
            raise ValueError(f"Soal nomor {index} belum memiliki pilihan: {', '.join(missing)}.")
        if question["correct_answer"] not in LETTERS:
            raise ValueError(f"Soal nomor {index} belum memiliki Kunci: A/B/C/D/E.")
    return normalize_exam({
        "title": metadata.get("judul") or "Impor Dokumen Soal",
        "subject": metadata.get("mata pelajaran") or "Umum",
        "className": metadata.get("kelas") or "Semua kelas",
        "instructions": metadata.get("petunjuk") or "Pilih satu jawaban yang paling tepat.",
        "questions": questions,
    })


def import_exam_document(filename: str, content: bytes) -> dict[str, Any]:
    suffix = filename.lower().rsplit(".", 1)[-1]
    if suffix == "docx":
        text = "\n".join(_docx_paragraphs(content))
    elif suffix == "pdf":
        try:
            from pypdf import PdfReader
        except ImportError as exc:
            raise RuntimeError("Konversi PDF membutuhkan pypdf. Instal dependensi admin_panel/requirements.txt.") from exc
        reader = PdfReader(io.BytesIO(content))
        text = "\n".join(page.extract_text() or "" for page in reader.pages)
    else:
        raise ValueError("Format dokumen yang didukung hanya DOCX dan PDF.")
    return parse_exam_text(text)


def export_exam_json(normalized: dict[str, Any]) -> bytes:
    questions = []
    for index, question in enumerate(normalized["questions"]):
        key = normalized["answer_keys"][index]
        questions.append({
            "id": index + 1,
            "prompt": question["prompt"],
            "options": question["options"],
            "correct_answer": key["correct_option"],
            "explanation": key.get("explanation", ""),
            "topic": question.get("topic", ""),
            "points": question.get("points", 1),
            **({"imageData": question["imageData"]} if question.get("imageData") else {}),
            **({"imageUrl": question["imageUrl"]} if question.get("imageUrl") else {}),
        })
    result = {
        "title": normalized.get("title", "Ujian"),
        "subject": normalized.get("subject", "Umum"),
        "className": normalized.get("class_name", "Semua kelas"),
        "instructions": normalized.get("instructions", ""),
        "questions": questions,
    }
    return json.dumps(result, ensure_ascii=False, indent=2).encode("utf-8")


def _export_lines(normalized: dict[str, Any]) -> list[tuple[str, bool]]:
    lines: list[tuple[str, bool]] = [
        (f"Judul: {normalized.get('title', '')}", True),
        (f"Mata Pelajaran: {normalized.get('subject', '')}", False),
        (f"Kelas: {normalized.get('class_name', 'Semua kelas')}", False),
        (f"Petunjuk: {normalized.get('instructions', '')}", False),
        ("", False),
    ]
    for index, question in enumerate(normalized["questions"]):
        key = normalized["answer_keys"][index]
        lines.append((f"{question['ordinal']}. {question['prompt']}", True))
        for letter in LETTERS:
            lines.append((f"{letter}. {question['options'].get(letter, '')}", False))
        lines.append((f"Kunci: {key['correct_option']}", False))
        if key.get("explanation"):
            lines.append((f"Pembahasan: {key['explanation']}", False))
        lines.append((f"Bobot: {question.get('points', 1)}", False))
        lines.append(("", False))
    return lines


def _add_docx_markdown_runs(paragraph, text: str) -> None:
    """Menulis **teks tebal** saja; bagian lainnya tetap normal."""
    pattern = re.compile(r"\*\*(.+?)\*\*")
    cursor = 0
    for match in pattern.finditer(str(text or "")):
        if match.start() > cursor:
            paragraph.add_run(str(text)[cursor:match.start()])
        run = paragraph.add_run(match.group(1))
        run.bold = True
        cursor = match.end()
    if cursor < len(str(text or "")):
        paragraph.add_run(str(text)[cursor:])


def _reportlab_markup(text: str) -> str:
    """Escapes text and converts only the supported bold markers to <b>."""
    from xml.sax.saxutils import escape
    value = str(text or "")
    chunks = re.split(r"(\*\*.+?\*\*)", value)
    output = []
    for chunk in chunks:
        if chunk.startswith("**") and chunk.endswith("**") and len(chunk) > 4:
            output.append(f"<b>{escape(chunk[2:-2])}</b>")
        else:
            output.append(escape(chunk))
    return "".join(output).replace("\n", "<br/>")

def export_exam_docx(normalized: dict[str, Any]) -> bytes:
    try:
        from docx import Document
        from docx.shared import Inches
    except ImportError as exc:
        raise RuntimeError("Ekspor DOCX membutuhkan python-docx.") from exc
    document = Document()
    document.add_heading(str(normalized.get("title", "Ujian")), level=1)
    document.add_paragraph(f"Mata Pelajaran: {normalized.get('subject', '')}")
    document.add_paragraph(f"Kelas: {normalized.get('class_name', 'Semua kelas')}")
    document.add_paragraph(f"Petunjuk: {normalized.get('instructions', '')}")
    for index, question in enumerate(normalized["questions"]):
        para = document.add_paragraph()
        para.add_run(f"{question['ordinal']}. ")
        _add_docx_markdown_runs(para, question["prompt"])
        image_data = question.get("imageData")
        if isinstance(image_data, str) and image_data:
            try:
                raw = image_data.split(",", 1)[1] if image_data.startswith("data:") else image_data
                document.add_picture(io.BytesIO(base64.b64decode(raw)), width=Inches(4.5))
            except Exception:
                document.add_paragraph("[Gambar tidak dapat disisipkan]")
        for letter in LETTERS:
            option_para = document.add_paragraph()
            option_para.add_run(f"{letter}. ")
            _add_docx_markdown_runs(option_para, question["options"].get(letter, ""))
        key = normalized["answer_keys"][index]
        document.add_paragraph(f"Kunci: {key['correct_option']}")
        if key.get("explanation"):
            explanation_para = document.add_paragraph()
            explanation_para.add_run("Pembahasan: ")
            _add_docx_markdown_runs(explanation_para, key["explanation"])
        document.add_paragraph(f"Bobot: {question.get('points', 1)}")
    output = io.BytesIO()
    document.save(output)
    return output.getvalue()


def export_exam_pdf(normalized: dict[str, Any]) -> bytes:
    try:
        from reportlab.lib.pagesizes import A4
        from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
        from reportlab.lib.enums import TA_JUSTIFY
        from reportlab.lib.units import mm
        from reportlab.pdfbase import pdfmetrics
        from reportlab.pdfbase.ttfonts import TTFont
        from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Image
        from reportlab.lib import colors
    except ImportError as exc:
        raise RuntimeError("Ekspor PDF membutuhkan reportlab.") from exc

    output = io.BytesIO()
    doc = SimpleDocTemplate(output, pagesize=A4, rightMargin=18*mm, leftMargin=18*mm, topMargin=16*mm, bottomMargin=16*mm)
    styles = getSampleStyleSheet()
    font_name = "Helvetica"
    for font_path in ("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf"):
        try:
            pdfmetrics.registerFont(TTFont("VersatileSans", font_path))
            font_name = "VersatileSans"
            break
        except Exception:
            continue
    normal = ParagraphStyle("VersatileNormal", parent=styles["BodyText"], fontName=font_name, fontSize=9, leading=13, alignment=TA_JUSTIFY, spaceAfter=4)
    title = ParagraphStyle("VersatileTitle", parent=styles["Title"], fontName="Helvetica-Bold", fontSize=16, leading=20, textColor=colors.HexColor("#1761B3"))
    story = [Paragraph(_reportlab_markup(normalized.get("title", "Ujian")), title), Spacer(1, 5), Paragraph(_reportlab_markup(f"Mata Pelajaran: {normalized.get('subject', '')}"), normal), Paragraph(_reportlab_markup(f"Kelas: {normalized.get('class_name', 'Semua kelas')}"), normal), Paragraph(_reportlab_markup(f"Petunjuk: {normalized.get('instructions', '')}"), normal), Spacer(1, 8)]
    for index, question in enumerate(normalized["questions"]):
        story.append(Paragraph(f"{question['ordinal']}. {_reportlab_markup(question.get('prompt', ''))}", normal))
        image_data = question.get("imageData")
        if isinstance(image_data, str) and image_data:
            try:
                raw = image_data.split(",", 1)[1] if image_data.startswith("data:") else image_data
                image_bytes = base64.b64decode(raw)
                image_buffer = io.BytesIO(image_bytes)
                image_buffer.seek(0)
                story.append(Image(image_buffer, width=110*mm, height=75*mm, kind="proportional"))
            except Exception:
                story.append(Paragraph("[Gambar tidak dapat disisipkan]", normal))
        for letter in LETTERS:
            story.append(Paragraph(f"{letter}. {_reportlab_markup(question['options'].get(letter, ''))}", normal))
        key = normalized["answer_keys"][index]
        story.append(Paragraph(f"Kunci: {key['correct_option']}", normal))
        if key.get("explanation"):
            story.append(Paragraph(f"Pembahasan: {_reportlab_markup(key['explanation'])}", normal))
        story.append(Spacer(1, 6))
    doc.build(story)
    return output.getvalue()


def synthetic_student_email(school_code: str, username: str) -> str:
    """Alamat alias login internal; tidak digunakan untuk mengirim email."""
    normalized = re.sub(r"[^a-z0-9]+", "", username.lower())
    if not normalized:
        raise ValueError("Username siswa harus memiliki huruf atau angka.")
    return f"student.{school_code}.{normalized}@login.versatilecbt.invalid"
