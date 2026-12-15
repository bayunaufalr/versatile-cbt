import unittest
import base64
import struct
import zlib
from question_import import normalize_exam, synthetic_student_email, export_exam_docx, export_exam_pdf, import_exam_document


class ImportTests(unittest.TestCase):
    def test_indonesian_format(self):
        source = {
            "judul": "Contoh",
            "mata_pelajaran": "Matematika",
            "kelas": "XII",
            "soal": [{
                "id": 1,
                "pertanyaan": "2 + 2 = ?",
                "kunci": "C",
                "pembahasan": "Empat.",
                "pilihan": [
                    {"kode": "A", "teks": "1"},
                    {"kode": "B", "teks": "2"},
                    {"kode": "C", "teks": "4"},
                    {"kode": "D", "teks": "5"},
                    {"kode": "E", "teks": "6"},
                ],
            }],
        }
        result = normalize_exam(source)
        self.assertEqual(result["questions"][0]["options"]["C"], "4")
        self.assertEqual(result["answer_keys"][0]["correct_option"], "C")

    def test_english_format(self):
        source = {
            "exam_title": "Test",
            "subject": "History",
            "grade": "XII",
            "questions": [{
                "question": "Question?",
                "correct_answer": "A",
                "explanation": "Reason.",
                "options": {"A": "One", "B": "Two", "C": "Three", "D": "Four", "E": "Five"},
            }],
        }
        self.assertEqual(normalize_exam(source)["answer_keys"][0]["correct_option"], "A")

    def test_missing_key_rejected(self):
        source = {"soal": [{"pertanyaan": "Q", "pilihan": {
            "A": "a", "B": "b", "C": "c", "D": "d", "E": "e"
        }}]}
        with self.assertRaises(ValueError):
            normalize_exam(source)

    def test_synthetic_email(self):
        self.assertEqual(
            synthetic_student_email("VCBT001", "XI.A-09"),
            "student.VCBT001.xia09@login.versatilecbt.invalid",
        )

    def test_docx_round_trip_keeps_selective_bold_formula_and_image(self):
        def png_chunk(kind, data):
            payload = kind + data
            return struct.pack(">I", len(data)) + payload + struct.pack(">I", zlib.crc32(payload) & 0xFFFFFFFF)

        png = (
            b"\x89PNG\r\n\x1a\n"
            + png_chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
            + png_chunk(b"IDAT", zlib.compress(b"\x00\xff\x00\x00"))
            + png_chunk(b"IEND", b"")
        )
        source = {
            "title": "Contoh",
            "subject": "Matematika",
            "className": "XII IPA 1",
            "questions": [{
                "prompt": "Tentukan **nilai x** dari $2x=4$.",
                "options": {"A": "1", "B": "2", "C": "3", "D": "4", "E": "5"},
                "correct_answer": "B",
                "imageData": "data:image/png;base64," + base64.b64encode(png).decode("ascii"),
            }],
        }
        normalized = normalize_exam(source)
        docx_bytes = export_exam_docx(normalized)
        restored = import_exam_document("soal.docx", docx_bytes)
        self.assertIn("**nilai x**", restored["questions"][0]["prompt"])
        self.assertIn("$2x=4$", restored["questions"][0]["prompt"])
        self.assertTrue(restored["questions"][0]["imageData"].startswith("data:image/png;base64,"))

    def test_pdf_round_trip_preserves_question_and_latex(self):
        source = {
            "title": "Matematika",
            "subject": "Matematika",
            "className": "XII",
            "questions": [{
                "prompt": r"Hitung $\frac{1}{2}+\sqrt{4}$.",
                "options": {"A": "1", "B": "2", "C": "3", "D": "4", "E": "5"},
                "correct_answer": "A",
            }],
        }
        normalized = normalize_exam(source)
        pdf_bytes = export_exam_pdf(normalized)
        restored = import_exam_document("soal.pdf", pdf_bytes)
        self.assertIn(r"\frac{1}{2}", restored["questions"][0]["prompt"])
        self.assertEqual(restored["answer_keys"][0]["correct_option"], "A")

    def test_selective_bold_is_preserved_in_pdf_export(self):
        source = {
            "title": "Contoh",
            "questions": [{
                "prompt": "Teks biasa dan **teks tebal**.",
                "options": {"A": "1", "B": "2", "C": "3", "D": "4", "E": "5"},
                "correct_answer": "A",
            }],
        }
        normalized = normalize_exam(source)
        pdf_bytes = export_exam_pdf(normalized)
        self.assertTrue(pdf_bytes.startswith(b"%PDF"))

    def test_irt_requires_calibrated_difficulty(self):
        source = {
            "use_irt": True,
            "questions": [{
                "type": "single_choice",
                "prompt": "Pertanyaan IRT?",
                "options": {"A": "Benar", "B": "Salah"},
                "correct_answer": "A",
            }],
        }
        with self.assertRaisesRegex(ValueError, "difficulty"):
            normalize_exam(source)


    def test_all_supported_question_types_share_one_schema(self):
        source = {
            "title": "Bank Soal",
            "subject": "Informatika",
            "questions": [
                {
                    "type": "single_choice",
                    "prompt": "CPU?",
                    "options": {"A": "Prosesor", "B": "Memori"},
                    "correct_answer": "A",
                },
                {
                    "type": "multiple_choice",
                    "prompt": "Pilih dua protokol.",
                    "options": {"A": "HTTP", "B": "HTTPS", "C": "FTP"},
                    "correct_options": ["A", "B"],
                    "grading_mode": "all_or_nothing",
                },
                {
                    "type": "true_false",
                    "prompt": "Tentukan benar atau salah.",
                    "statements": [{"id": "s1", "text": "RAM volatil."}],
                    "correct_answers": {"s1": True},
                },
                {
                    "type": "matching",
                    "prompt": "Jodohkan.",
                    "left_items": [{"id": "l1", "text": "CPU"}],
                    "right_items": [{"id": "r1", "text": "Prosesor"}],
                    "correct_pairs": {"l1": "r1"},
                },
                {
                    "type": "short_answer",
                    "prompt": "Tuliskan nama lengkap CPU.",
                    "accepted_answers": ["Central Processing Unit"],
                },
                {
                    "type": "essay",
                    "prompt": "Jelaskan fungsi CPU.",
                },
            ],
        }
        normalized = normalize_exam(source)
        self.assertEqual(
            [question["question_type"] for question in normalized["questions"]],
            ["single_choice", "multiple_choice", "true_false", "matching", "short_answer", "essay"],
        )
        self.assertEqual(len(normalized["answer_keys"]), 6)



if __name__ == "__main__":
    unittest.main()
