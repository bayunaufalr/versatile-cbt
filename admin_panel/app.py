from __future__ import annotations

import base64
import csv
import hashlib
import io
import json
import re
import secrets
import uuid
from datetime import date, datetime, time, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

import firebase_admin
import requests
import streamlit as st
from firebase_admin import auth, credentials, firestore

from question_import import (
    normalize_exam, import_exam_document, export_exam_json, export_exam_docx, export_exam_pdf,
)
from assignment_attachments import decode_attachment_chunks
from scoring import grade_exam
from role_labels import display_person_name, display_role_name

TIMEZONE = ZoneInfo("Asia/Jakarta")
IDENTITY_URL = "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword"
LETTERS = ("A", "B", "C", "D", "E")

st.set_page_config(page_title="Versatile CBT | Panel Administrasi", page_icon="📝", layout="wide")


# -----------------------------------------------------------------------------
# FIREBASE
# -----------------------------------------------------------------------------
def initialize_firebase():
    """Inisialisasi Firebase lokal maupun Streamlit Community Cloud."""
    project_id = st.secrets.get("FIREBASE_PROJECT_ID", "").strip()
    web_api_key = st.secrets.get("FIREBASE_WEB_API_KEY", "").strip()
    service_path = st.secrets.get("FIREBASE_SERVICE_ACCOUNT_PATH", "").strip()
    service_account_json = st.secrets.get("FIREBASE_SERVICE_ACCOUNT_JSON", "").strip()

    if not project_id:
        st.error("FIREBASE_PROJECT_ID belum diisi pada Streamlit Secrets.")
        st.stop()

    credential = None
    if service_account_json:
        try:
            service_account_info = json.loads(service_account_json)
        except json.JSONDecodeError as exc:
            st.error(f"FIREBASE_SERVICE_ACCOUNT_JSON bukan JSON yang valid: {exc}")
            st.stop()
        if not isinstance(service_account_info, dict):
            st.error("Service Account harus berupa objek JSON.")
            st.stop()
        if service_account_info.get("project_id") != project_id:
            st.error("Project ID pada Service Account tidak cocok dengan FIREBASE_PROJECT_ID.")
            st.stop()
        credential = credentials.Certificate(service_account_info)
    elif service_path:
        absolute_path = Path(__file__).resolve().parent / service_path
        if not absolute_path.exists():
            st.error(f"File service account tidak ditemukan: {absolute_path}")
            st.stop()
        credential = credentials.Certificate(str(absolute_path))
    else:
        st.error(
            "Service Account belum dikonfigurasi. Untuk lokal isi "
            "FIREBASE_SERVICE_ACCOUNT_PATH. Untuk Streamlit Cloud isi "
            "FIREBASE_SERVICE_ACCOUNT_JSON pada bagian Secrets."
        )
        st.stop()

    if not web_api_key:
        st.error("FIREBASE_WEB_API_KEY belum diisi pada Streamlit Secrets.")
        st.stop()

    if not firebase_admin._apps:
        firebase_admin.initialize_app(credential, {"projectId": project_id})

    return firestore.client(), project_id, web_api_key


# Inisialisasi ditangani oleh file utama ini, bukan oleh halaman/komponen terpisah.
db, PROJECT_ID, WEB_API_KEY = initialize_firebase()


# -----------------------------------------------------------------------------
# UTILITAS UMUM
# -----------------------------------------------------------------------------
def local_now() -> datetime:
    return datetime.now(TIMEZONE)


def to_local_datetime(value) -> datetime | None:
    """Konversi Firestore Timestamp/datetime menjadi waktu Asia/Jakarta."""
    if value is None:
        return None
    if hasattr(value, "to_datetime") and not isinstance(value, datetime):
        value = value.to_datetime()
    if not isinstance(value, datetime):
        return None
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(TIMEZONE)


def display_datetime(value) -> str:
    parsed = to_local_datetime(value)
    return parsed.strftime("%d-%m-%Y %H:%M:%S WIB") if parsed else "Belum diatur"


def exam_status(exam: dict) -> str:
    if not exam.get("isPublished", False):
        return "Draft / Tidak dipublikasikan"
    starts = to_local_datetime(exam.get("startsAt"))
    ends = to_local_datetime(exam.get("endsAt"))
    now = local_now()
    if not starts or not ends:
        return "Jadwal belum lengkap"
    if now < starts:
        return "Terjadwal"
    if starts <= now <= ends:
        return "Sedang berlangsung"
    return "Sudah berakhir"


def safe_text(value, default: str = "-") -> str:
    if value is None or str(value).strip() == "":
        return default
    return str(value)


def current_school_code() -> str:
    """Kode tenant aktif; Administrator Utama dapat memilih semua sekolah."""
    profile = st.session_state.get("admin_profile") or {}
    if profile.get("role") == "platform_admin":
        code = str(
            st.session_state.get("platform_active_school_code")
            or profile.get("schoolCode")
            or ""
        ).strip().upper()
    else:
        code = str(profile.get("schoolCode") or "").strip().upper()
    if not code:
        raise PermissionError("Pilih sekolah yang akan dikelola terlebih dahulu.")
    return code


def current_school_info() -> dict:
    """Memuat identitas publik tenant; dokumen sekolah tidak berisi data rahasia."""
    code = current_school_code()
    snapshot = db.collection("schools").document(code).get()
    if not snapshot.exists:
        return {"schoolName": "Sekolah", "shortName": "Sekolah", "tagline": "Sistem Ujian Digital", "logoUrl": ""}
    data = snapshot.to_dict() or {}
    return {
        "schoolName": str(data.get("schoolName") or "Sekolah"),
        "shortName": str(data.get("shortName") or data.get("schoolName") or "Sekolah"),
        "tagline": str(data.get("tagline") or "Sistem Ujian Digital"),
        "logoUrl": str(data.get("logoUrl") or ""),
        "isActive": data.get("isActive", True),
    }


def login_with_email_password(email: str, password: str) -> dict:
    if not WEB_API_KEY:
        raise RuntimeError("FIREBASE_WEB_API_KEY belum diisi pada Streamlit Secrets.")
    response = requests.post(
        IDENTITY_URL,
        params={"key": WEB_API_KEY},
        json={"email": email.strip(), "password": password, "returnSecureToken": True},
        timeout=20,
    )
    try:
        payload = response.json()
    except ValueError as exc:
        raise ValueError("Respons login Firebase tidak dapat dibaca.") from exc
    if response.status_code != 200:
        message = payload.get("error", {}).get("message", "Login Firebase gagal.")
        message = (
            message.replace("EMAIL_NOT_FOUND", "Email tidak ditemukan.")
            .replace("INVALID_PASSWORD", "Password salah.")
            .replace("INVALID_LOGIN_CREDENTIALS", "Email atau password salah.")
        )
        raise ValueError(message)

    claims = auth.verify_id_token(payload["idToken"])
    uid = claims["uid"]
    user_ref = db.collection("users").document(uid)
    profile_snapshot = user_ref.get()
    if not profile_snapshot.exists:
        raise PermissionError("Profil akun belum dibuat oleh administrator sekolah.")
    profile_data = profile_snapshot.to_dict() or {}
    school_code = str(profile_data.get("schoolCode") or "").strip().upper()
    role = profile_data.get("role")

    if role not in ("admin", "super_admin", "teacher", "platform_admin"):
        raise PermissionError("Akun ini tidak memiliki hak akses panel administrator.")

    if role != "platform_admin":
        if not re.fullmatch(r"[A-Za-z0-9_-]{3,32}", school_code):
            raise PermissionError("Profil akun belum memiliki kode sekolah yang valid.")
        school_ref = db.collection("schools").document(school_code)
        school_snapshot = school_ref.get()
        if not school_snapshot.exists:
            school_ref.set({
                "schoolCode": school_code,
                "schoolName": "Sekolah",
                "shortName": "Sekolah",
                "tagline": "Sistem Ujian Digital",
                "logoUrl": "",
                "isActive": True,
                "createdAt": firestore.SERVER_TIMESTAMP,
                "createdBy": uid,
            })
        elif (school_snapshot.to_dict() or {}).get("isActive") is False:
            raise PermissionError("Akses sekolah ini sedang dinonaktifkan.")

    return {"uid": uid, "profile": profile_data, "id_token": payload["idToken"]}


def login_view() -> None:
    st.title("Versatile CBT")
    st.caption("Panel administrasi ujian untuk berbagai sekolah.")
    st.info("Masuk sebagai Administrator Utama, Administrator sekolah, atau Guru. Administrator Utama dapat memilih seluruh sekolah.")
    with st.form("admin_login"):
        email = st.text_input("Email akun guru/admin")
        password = st.text_input("Password", type="password")
        submitted = st.form_submit_button("Masuk", use_container_width=True)
    if submitted:
        try:
            signed = login_with_email_password(email, password)
            st.session_state["admin_user_id"] = signed["uid"]
            st.session_state["admin_profile"] = signed["profile"]
            st.success("Login berhasil.")
            st.rerun()
        except Exception as exc:
            st.error(f"Tidak dapat masuk: {exc}")


def is_logged_in() -> bool:
    return bool(st.session_state.get("admin_user_id") and st.session_state.get("admin_profile"))


def _password_hash(password: str) -> dict:
    salt = secrets.token_bytes(16)
    derived = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, 120000, dklen=32)
    return {"salt": salt.hex(), "hash": derived.hex(), "algorithm": "pbkdf2-sha256", "iterations": 120000}


def _can_manage_exam(exam: dict) -> bool:
    """Admin/guru sekolah dapat mengelola semua ujian sekolah, termasuk ujian lama."""
    profile = st.session_state.get("admin_profile", {})
    role = profile.get("role")
    if role == "platform_admin":
        return True
    if profile.get("schoolCode") != current_school_code() or exam.get("schoolCode") != current_school_code():
        return False
    if role in ("admin", "super_admin"):
        return True
    if role == "teacher":
        subjects = {str(item).strip().casefold() for item in profile.get("subjects", [])}
        return str(exam.get("subject", "")).strip().casefold() in subjects
    return False


# -----------------------------------------------------------------------------
# AKUN
# -----------------------------------------------------------------------------
def create_account() -> None:
    st.subheader("Buat akun baru")
    profile = st.session_state["admin_profile"]
    role_name = profile.get("role")
    platform_admin = role_name == "platform_admin"
    can_create_teacher = role_name in ("super_admin", "platform_admin")
    can_create_admin = platform_admin

    school_options = {}
    if platform_admin:
        school_options = {
            doc.id: str((doc.to_dict() or {}).get("schoolName") or doc.id)
            for doc in db.collection("schools").stream()
        }

    with st.form("create_account", clear_on_submit=True):
        target_school = current_school_code()
        if platform_admin and school_options:
            default_code = current_school_code() if current_school_code() in school_options else next(iter(school_options))
            target_school = st.selectbox(
                "Sekolah tujuan",
                list(school_options),
                index=list(school_options).index(default_code),
                format_func=lambda code: f"{code} • {school_options[code]}",
            )
        roles = ["student"]
        if can_create_teacher:
            roles.append("teacher")
        if can_create_admin:
            roles.append("admin")
        role = st.selectbox(
            "Jenis akun",
            roles,
            format_func=lambda value: {"student": "Siswa", "teacher": "Guru", "admin": "Administrator sekolah"}[value],
        )
        name = st.text_input("Nama lengkap")
        email = st.text_input("Alamat e-mail peserta/guru/admin")
        username = st.text_input("Username / Nomor peserta", disabled=role != "student")
        student_number = st.text_input("Nomor induk siswa", disabled=role != "student")
        class_name = st.text_input("Kelas", disabled=role != "student")
        known_subjects = sorted({str((doc.to_dict() or {}).get("subject", "")).strip() for doc in db.collection("exams").where("schoolCode", "==", target_school).stream() if (doc.to_dict() or {}).get("subject")})
        teacher_subjects = st.multiselect("Mapel yang diampu", known_subjects, disabled=role != "teacher")
        password = st.text_input("Password awal (minimal 8 karakter)", type="password")
        submitted = st.form_submit_button("Buat akun", use_container_width=True)

    if submitted:
        if not name.strip() or not email.strip() or "@" not in email or len(password) < 8:
            st.error("Nama dan e-mail wajib diisi. Pastikan e-mail valid dan password minimal 8 karakter.")
            return
        if role == "student" and (not username.strip() or not student_number.strip() or not class_name.strip()):
            st.error("Username, nomor peserta, dan kelas wajib diisi untuk akun siswa.")
            return
        if role == "teacher" and not teacher_subjects:
            st.error("Pilih minimal satu mata pelajaran untuk guru.")
            return
        if not target_school:
            st.error("Sekolah tujuan belum tersedia.")
            return
        try:
            normalized_email = email.strip().lower()
            normalized_username = "".join(ch for ch in username.strip().lower() if ch.isalnum()) if role == "student" else normalized_email
            user = auth.create_user(
                email=normalized_email,
                password=password,
                display_name=name.strip(),
                email_verified=False,
                disabled=False,
            )
            auth.set_custom_user_claims(user.uid, {"role": role, "schoolCode": target_school})
            db.collection("users").document(user.uid).set({
                "schoolCode": target_school,
                "role": role,
                "email": normalized_email,
                "username": normalized_username,
                "fullName": name.strip(),
                "studentNumber": student_number.strip() or None if role == "student" else None,
                "className": class_name.strip() or None if role == "student" else None,
                "subjects": teacher_subjects if role == "teacher" else [],
                "kioskEnabled": False,
                "createdBy": st.session_state["admin_user_id"],
                "createdAt": firestore.SERVER_TIMESTAMP,
                "updatedAt": firestore.SERVER_TIMESTAMP,
            })
            st.success(f"Akun {name} berhasil dibuat untuk sekolah {target_school}.")
        except Exception as exc:
            st.error(f"Gagal membuat akun: {exc}")


def account_list() -> None:
    st.subheader("Akun peserta dan guru")
    rows = []
    try:
        docs = list(db.collection("users").where("schoolCode", "==", current_school_code()).stream())
        for doc in docs:
            data = doc.to_dict() or {}
            rows.append({
                "Nama": data.get("fullName"),
                "Email": data.get("email"),
                "Username": data.get("username"),
                "Nomor peserta": data.get("studentNumber"),
                "Kelas": data.get("className"),
                "Peran": display_role_name(data.get("role")),
                "Kiosk Mode": data.get("kioskEnabled", False),
            })
        if rows:
            st.dataframe(rows, use_container_width=True, hide_index=True)
        else:
            st.info("Belum ada akun.")
        teacher_docs = [doc for doc in docs if (doc.to_dict() or {}).get("role") == "teacher"]
        if teacher_docs:
            st.divider()
            st.markdown("#### Atur mapel guru")
            teacher_map = {doc.id: doc.to_dict() or {} for doc in teacher_docs}
            selected_teacher = st.selectbox(
                "Pilih guru",
                list(teacher_map),
                format_func=lambda uid: f"{teacher_map[uid].get('fullName', 'Guru')} | {teacher_map[uid].get('email', '')}",
                key="teacher_subject_assignment_uid",
            )
            known_subjects = sorted({str((exam.to_dict() or {}).get("subject", "")).strip() for exam in db.collection("exams").where("schoolCode", "==", current_school_code()).stream() if (exam.to_dict() or {}).get("subject")})
            current_subjects = teacher_map[selected_teacher].get("subjects", [])
            selected_subjects = st.multiselect("Mapel yang boleh diakses", known_subjects, default=[x for x in current_subjects if x in known_subjects], key=f"teacher_subjects_{selected_teacher}")
            if st.button("Simpan hak akses mapel", key="save_teacher_subjects"):
                db.collection("users").document(selected_teacher).update({"subjects": selected_subjects})
                st.success("Hak akses mapel guru berhasil diperbarui.")
                st.rerun()
    except Exception as exc:
        st.error(f"Gagal memuat akun: {exc}")
    st.divider()
    create_account()


# -----------------------------------------------------------------------------
# IMPOR DAN PEMBUATAN UJIAN
# -----------------------------------------------------------------------------
def _write_exam(normalized: dict, settings: dict, created_by: str) -> str:
    exam_id = str(uuid.uuid4())
    exam_ref = db.collection("exams").document(exam_id)
    exam_doc = {
        "schoolCode": current_school_code(),
        'createdBy': created_by,
        'createdByName': str(st.session_state.get("admin_profile", {}).get("fullName") or st.session_state.get("admin_profile", {}).get("email") or "Guru/Admin"),
        'createdByEmail': str(st.session_state.get("admin_profile", {}).get("email") or ""),
        'useIRT': bool(settings.get("use_irt", normalized.get("use_irt", False))),
        'irtModel': normalized.get("irt_model", "rasch_1pl"),
        'title': normalized["title"],
        "subject": normalized["subject"],
        "className": settings["class_name"] or None,
        "instructions": normalized["instructions"],
        "durationMinutes": settings["duration"],
        "minimumDurationMinutes": settings["minimum_duration"],
        "questionCount": len(normalized["questions"]),
        "startsAt": settings["starts_at"],
        "endsAt": settings["ends_at"],
        "requiresPassword": settings["password_enabled"],
        "passwordProof": _password_hash(settings["password"]) if settings["password_enabled"] else None,
        "allowRetake": settings["allow_retake"],
        "maxAttempts": settings["max_attempts"],
        "showScore": settings["show_score"],
        "showAnswerSummary": settings["show_answer_summary"],
        "showAnswerKey": settings["show_answer_key"],
        "requireKiosk": settings["require_kiosk"],
        "isPublished": settings["publish"],
        "createdAt": firestore.SERVER_TIMESTAMP,
        "updatedAt": firestore.SERVER_TIMESTAMP,
    }

    batch = db.batch()
    operation_count = 0
    batch.set(exam_ref, exam_doc)
    operation_count += 1
    for question in normalized["questions"]:
        question_id = f"q{question['ordinal']:04d}"
        qref = exam_ref.collection("questions").document(question_id)
        kref = exam_ref.collection("answerKeys").document(question_id)
        question_doc = {
            "ordinal": question["ordinal"],
            "topic": question["topic"],
            "prompt": question["prompt"],
            "questionType": question["question_type"],
            "gradingMode": question["grading_mode"],
            "difficulty": question.get("difficulty", 0),
            "points": question["points"],
            **({"options": question["options"]} if "options" in question else {}),
            **({"statements": question["statements"]} if "statements" in question else {}),
            **({"leftItems": question["left_items"]} if "left_items" in question else {}),
            **({"rightItems": question["right_items"]} if "right_items" in question else {}),
            **({"acceptedAnswers": question["accepted_answers"]} if "accepted_answers" in question else {}),
            **({"imageData": question["imageData"]} if question.get("imageData") else {}),
            **({"imageUrl": question["imageUrl"]} if question.get("imageUrl") else {}),
        }
        key = normalized["answer_keys"][question["ordinal"] - 1]
        key_doc = {
            "questionType": key["question_type"],
            "explanation": key.get("explanation", ""),
            **({"correctOption": key["correct_option"]} if "correct_option" in key else {}),
            **({"correctOptions": key["correct_options"]} if "correct_options" in key else {}),
            **({"correctAnswers": key["correct_answers"]} if "correct_answers" in key else {}),
            **({"correctPairs": key["correct_pairs"]} if "correct_pairs" in key else {}),
            **({"manualGrading": key["manual_grading"]} if "manual_grading" in key else {}),
            **({"difficulty": question.get("difficulty", 0)} if normalized.get("use_irt") else {}),
        }
        batch.set(qref, question_doc)
        batch.set(kref, key_doc)
        operation_count += 2
        if question.get("imageData") and len(str(question["imageData"])) > 550_000:
            raise ValueError(f"Gambar pada soal {question['ordinal']} terlalu besar. Maksimal sekitar 400 KB per gambar.")
        if operation_count >= 450:
            batch.commit()
            batch = db.batch()
            operation_count = 0
    if operation_count:
        batch.commit()
    return exam_id


def exam_creation() -> None:
    st.subheader("Buat ujian dari JSON, Word, atau PDF")
    st.caption("Impor JSON, DOCX, atau PDF berbasis teks. Word/PDF mengikuti template nomor soal, pilihan A-E, Kunci, dan Pembahasan. PDF hasil scan tanpa teks tidak dapat dibaca otomatis. Rumus LaTeX dirender di APK; pada dokumen ekspor, kode LaTeX dipertahankan sebagai teks.")
    if "exam_upload_version" not in st.session_state:
        st.session_state["exam_upload_version"] = 0

    message = st.session_state.pop("exam_created_message", None)
    if message:
        st.success(message)

    uploads = st.file_uploader(
        "Pilih satu atau beberapa file soal (JSON, DOCX, PDF)",
        type=["json", "docx", "pdf"],
        accept_multiple_files=True,
        key=f"exam_json_upload_{st.session_state['exam_upload_version']}",
    )
    if not uploads:
        st.info(r"Template: Judul:, Mata Pelajaran:, Kelas:, Petunjuk:, lalu 1. Soal, A-E, Kunci: C, dan Pembahasan: (opsional). Gunakan **teks tebal** untuk menebalkan bagian tertentu. Rumus gunakan $...$, \( ... \), atau $$...$$. JSON dapat memuat imageData (base64) atau imageUrl.")
        return

    normalized_files = []
    for uploaded in uploads:
        try:
            raw_file = uploaded.getvalue()
            if uploaded.name.lower().endswith(".json"):
                normalized = normalize_exam(json.loads(raw_file.decode("utf-8-sig")))
            else:
                normalized = import_exam_document(uploaded.name, raw_file)
            normalized_files.append((uploaded.name, normalized))
        except Exception as exc:
            st.error(f"{uploaded.name}: {exc}")
    if not normalized_files:
        return
    if st.session_state.get("admin_profile", {}).get("role") == "teacher":
        allowed_subjects = {str(item).strip().casefold() for item in st.session_state["admin_profile"].get("subjects", [])}
        blocked = [exam["subject"] for _, exam in normalized_files if str(exam["subject"]).strip().casefold() not in allowed_subjects]
        if blocked:
            st.error("Guru hanya dapat membuat ujian untuk mapel yang diampu: " + ", ".join(sorted(set(blocked))))
            return

    st.success(f"{len(normalized_files)} file berhasil divalidasi.")
    for filename, exam in normalized_files:
        st.write(f"**{filename}** — {exam['title']} • {exam['subject']} • {len(exam['questions'])} soal")

    now_local = local_now()
    default_start = now_local + timedelta(minutes=5)
    default_end = now_local + timedelta(hours=3)
    default_class = normalized_files[0][1]["class_name"]
    with st.form("exam_settings"):
        st.markdown("**Pengaturan berlaku untuk semua file yang dipilih**")
        duration = st.number_input("Durasi ujian (menit)", min_value=1, max_value=600, value=120)
        minimum_duration = st.number_input("Waktu minimal sebelum peserta boleh mengumpulkan (menit)", min_value=0, max_value=int(duration), value=min(70, int(duration)), help="Isi 0 jika peserta boleh mengumpulkan kapan saja.")
        class_name = st.text_input("Kelas sasaran", value="" if default_class == "Semua kelas" else default_class, help="Bisa satu kelas atau beberapa kelas dipisahkan koma, misalnya XII IPA 1, XII IPA 2.")
        col1, col2 = st.columns(2)
        with col1:
            start_date = st.date_input("Tanggal mulai", value=default_start.date())
            start_time = st.time_input("Jam mulai", value=default_start.time().replace(second=0, microsecond=0))
        with col2:
            end_date = st.date_input("Tanggal berakhir", value=default_end.date())
            end_time = st.time_input("Jam berakhir", value=default_end.time().replace(second=0, microsecond=0))
        password_enabled = st.checkbox("Wajib menggunakan password ujian")
        exam_password = st.text_input("Password ujian", type="password", disabled=not password_enabled)
        if password_enabled:
            st.warning("Password ujian adalah penghalang akses dasar pada aplikasi siswa, bukan proteksi anti-bypass tingkat tinggi.")
        allow_retake = st.checkbox("Peserta boleh mengulang ujian")
        unlimited = st.checkbox("Percobaan tanpa batas", disabled=not allow_retake)
        max_attempts = st.number_input("Maksimal percobaan", min_value=1, max_value=20, value=2, disabled=(not allow_retake or unlimited))
        show_score = st.checkbox("Tampilkan nilai setelah peserta submit", value=False, help="Pada Firebase Spark, nilai dihitung saat guru/admin menekan tombol penilaian di tab Hasil. Setelah dinilai, nilai disinkronkan langsung ke APK siswa.")
        show_answer_summary = st.checkbox("Tampilkan ringkasan soal dan jawaban peserta setelah penilaian", value=False)
        show_answer_key = st.checkbox("Tampilkan kunci jawaban dan pembahasan setelah ujian", value=False, disabled=not show_answer_summary)
        require_kiosk = st.checkbox("Wajibkan Kiosk Mode pada perangkat peserta", value=False)
        use_irt = st.checkbox(
            "Gunakan penilaian IRT (Rasch 1PL)",
            value=bool(normalized_files[0][1].get("use_irt", False)),
            help="IRT Rasch 1PL memerlukan butir objektif dikotomis, mode semua-benar untuk soal kompleks, dan parameter difficulty terkalibrasi pada setiap butir. Isian/essay manual dan skor parsial tidak dapat digabung.",
        )
        publish = st.checkbox("Publikasikan ujian setelah dibuat", value=False)
        submitted = st.form_submit_button("Simpan semua ujian", use_container_width=True)

    if submitted:
        starts_at = datetime.combine(start_date, start_time, TIMEZONE)
        ends_at = datetime.combine(end_date, end_time, TIMEZONE)
        if ends_at <= starts_at:
            st.error("Waktu berakhir harus sesudah waktu mulai.")
            return
        if password_enabled and not exam_password:
            st.error("Password ujian wajib diisi.")
            return
        if use_irt:
            try:
                for _, candidate in normalized_files:
                    if any(
                        q["question_type"] in {"short_answer", "essay"}
                        or (q["question_type"] != "single_choice" and q["grading_mode"] != "all_or_nothing")
                        for q in candidate["questions"]
                    ):
                        raise ValueError("IRT Rasch 1PL hanya dapat digunakan pada soal objektif dikotomis. Soal manual dan mode parsial tidak dapat digabung.")
                    if any(not isinstance(q.get("difficulty"), (int, float)) for q in candidate["questions"]):
                        raise ValueError("Setiap soal IRT wajib memiliki parameter difficulty Rasch yang sudah dikalibrasi.")
            except ValueError as exc:
                st.error(str(exc))
                return

        settings = {
            "use_irt": use_irt,
            "duration": int(duration),
            "minimum_duration": min(int(minimum_duration), int(duration)),
            "class_name": class_name.strip(),
            "starts_at": starts_at,
            "ends_at": ends_at,
            "password_enabled": password_enabled,
            "password": exam_password,
            "allow_retake": allow_retake,
            "max_attempts": 0 if allow_retake and unlimited else (int(max_attempts) if allow_retake else 1),
            "show_score": show_score,
            "show_answer_summary": show_answer_summary,
            "show_answer_key": show_answer_key and show_answer_summary,
            "require_kiosk": require_kiosk,
            "use_irt": use_irt,
            "publish": publish,
        }
        try:
            created_ids = [_write_exam(normalized, settings, st.session_state["admin_user_id"]) for _, normalized in normalized_files]
            st.session_state["exam_created_message"] = f"Berhasil membuat {len(created_ids)} ujian di Firebase Firestore."
            st.session_state["exam_upload_version"] += 1
            st.rerun()
        except Exception as exc:
            st.error(f"Gagal menyimpan ujian ke Firestore: {exc}")


# -----------------------------------------------------------------------------
# KELOLA UJIAN: DAFTAR, DETAIL, EDIT METADATA/JADWAL, EDIT SOAL, HAPUS
# -----------------------------------------------------------------------------
def fetch_school_exams() -> list[dict]:
    documents = db.collection("exams").where("schoolCode", "==", current_school_code()).stream()
    exams = [doc.to_dict() | {"id": doc.id} for doc in documents]
    exams = [exam for exam in exams if _can_manage_exam(exam)]
    exams.sort(
        key=lambda item: to_local_datetime(item.get("startsAt")) or datetime.min.replace(tzinfo=TIMEZONE),
        reverse=True,
    )
    return exams


def load_exam_questions(exam_id: str) -> list[dict]:
    exam_ref = db.collection("exams").document(exam_id)
    question_docs = list(exam_ref.collection("questions").stream())
    key_docs = list(exam_ref.collection("answerKeys").stream())
    key_map = {doc.id: doc.to_dict() or {} for doc in key_docs}
    questions = []
    for doc in question_docs:
        data = doc.to_dict() or {}
        key = key_map.get(doc.id, {})
        questions.append({
            "id": doc.id,
            "ordinal": int(data.get("ordinal", 0) or 0),
            "topic": data.get("topic", ""),
            "prompt": data.get("prompt", ""),
            "questionType": data.get("questionType", "single_choice"),
            "gradingMode": data.get("gradingMode", "partial"),
            "options": data.get("options", {}) or {},
            "statements": data.get("statements", []) or [],
            "leftItems": data.get("leftItems", []) or [],
            "rightItems": data.get("rightItems", []) or [],
            "points": float(data.get("points", 1) or 1),
            "difficulty": float(data.get("difficulty", 0) or 0),
            "imageData": data.get("imageData"),
            "imageUrl": data.get("imageUrl"),
            **key,
        })
    questions.sort(key=lambda item: item["ordinal"])
    return questions



def _format_exam_row(exam: dict) -> dict:
    return {
        "Judul ujian": safe_text(exam.get("title")),
        "Mata pelajaran": safe_text(exam.get("subject")),
        "Kelas sasaran": safe_text(exam.get("className"), "Semua kelas"),
        "Jumlah soal": exam.get("questionCount", 0),
        "Durasi (menit)": exam.get("durationMinutes", "-"),
        "Minimal (menit)": exam.get("minimumDurationMinutes", 70),
        "Mulai (WIB)": display_datetime(exam.get("startsAt")),
        "Berakhir (WIB)": display_datetime(exam.get("endsAt")),
        "Status": exam_status(exam),
        "Publikasi": "Ya" if exam.get("isPublished") else "Tidak",
        "Boleh mengulang": "Ya" if exam.get("allowRetake") else "Tidak",
    }


def _render_exam_details(exam: dict, questions: list[dict]) -> None:
    st.markdown("#### Detail ujian")
    status = exam_status(exam)
    c1, c2, c3, c4 = st.columns(4)
    c1.metric("Mapel", safe_text(exam.get("subject")))
    c2.metric("Kelas", safe_text(exam.get("className"), "Semua kelas"))
    c3.metric("Jumlah soal", len(questions))
    c4.metric("Durasi", f"{exam.get('durationMinutes', 0)} menit")

    detail_left, detail_right = st.columns(2)
    with detail_left:
        st.write(f"**Judul:** {safe_text(exam.get('title'))}")
        st.write(f"**ID ujian:** `{exam.get('id')}`")
        st.write(f"**Mulai:** {display_datetime(exam.get('startsAt'))}")
        st.write(f"**Berakhir:** {display_datetime(exam.get('endsAt'))}")
        st.write(f"**Status sekarang:** {status}")
    with detail_right:
        st.write(f"**Dipublikasikan:** {'Ya' if exam.get('isPublished') else 'Tidak'}")
        st.write(f"**Password ujian:** {'Wajib' if exam.get('requiresPassword') else 'Tidak'}")
        st.write(f"**Percobaan ulang:** {'Tanpa batas' if exam.get('allowRetake') and int(exam.get('maxAttempts', 0) or 0) == 0 else ('Maks. ' + str(exam.get('maxAttempts')) if exam.get('allowRetake') else 'Tidak')}")
        st.write(f"**Nilai ditampilkan:** {'Ya' if exam.get('showScore') else 'Tidak'}")
        st.write(f"**Ringkasan jawaban:** {'Ya' if exam.get('showAnswerSummary') else 'Tidak'}")
        st.write(f"**Kunci jawaban ditampilkan:** {'Ya' if exam.get('showAnswerKey') else 'Tidak'}")
        st.write(f"**Waktu minimal:** {exam.get('minimumDurationMinutes', 70)} menit")
        st.write(f"**Kiosk Mode:** {'Wajib' if exam.get('requireKiosk') else 'Tidak wajib'}")
        st.write(f"**Dibuat:** {display_datetime(exam.get('createdAt'))}")
    st.write("**Petunjuk ujian:**")
    st.write(safe_text(exam.get("instructions"), "Tidak ada petunjuk."))

    with st.expander(f"Lihat seluruh isi soal ({len(questions)} soal) dan kunci jawaban", expanded=False):
        if not questions:
            st.info("Ujian ini belum memiliki dokumen soal.")
        for question in questions:
            qtype = str(question.get("questionType", "single_choice"))
            label = f"Soal {question['ordinal']:03d} • {qtype} • {safe_text(question['topic'], 'Tanpa topik')} • {question['points']:g} poin"
            with st.container(border=True):
                st.markdown(f"**{label}**")
                st.markdown(question["prompt"] or "*(Pertanyaan kosong)*")
                if question.get("imageData"):
                    try:
                        st.image(base64.b64decode(question["imageData"].split(",", 1)[-1]), use_container_width=True)
                    except Exception:
                        st.caption("Gambar soal tidak dapat ditampilkan.")
                elif question.get("imageUrl"):
                    st.image(question["imageUrl"], use_container_width=True)
                if qtype in {"single_choice", "multiple_choice"}:
                    for letter, option in (question.get("options") or {}).items():
                        st.write(f"**{letter}.** {safe_text(option, '(kosong)')}")
                elif qtype == "true_false":
                    for statement in question.get("statements", []):
                        st.write(f"• {safe_text(statement.get('text', statement))}")
                elif qtype == "matching":
                    st.write("**Pasangan kiri:**")
                    st.write(question.get("leftItems", []))
                    st.write("**Pasangan kanan:**")
                    st.write(question.get("rightItems", []))
                if qtype == "single_choice":
                    st.success(f"Kunci jawaban: {question.get('correctOption', '-')}")
                elif qtype == "multiple_choice":
                    st.success(f"Kunci jawaban: {', '.join(question.get('correctOptions', []))}")
                elif qtype == "true_false":
                    st.success(f"Kunci benar/salah: {question.get('correctAnswers', {})}")
                elif qtype == "matching":
                    st.success(f"Kunci pasangan: {question.get('correctPairs', {})}")
                else:
                    st.info("Jenis soal ini dinilai manual oleh guru/admin.")
                if question.get("explanation"):
                    st.caption("Pembahasan")
                    st.write(question["explanation"])


def _save_exam_settings(exam_id: str, existing: dict, submitted_values: dict) -> None:
    starts_at = datetime.combine(submitted_values["start_date"], submitted_values["start_time"], TIMEZONE)
    ends_at = datetime.combine(submitted_values["end_date"], submitted_values["end_time"], TIMEZONE)
    if ends_at <= starts_at:
        raise ValueError("Waktu berakhir harus sesudah waktu mulai.")

    requires_password = submitted_values["requires_password"]
    password_proof = existing.get("passwordProof")
    if not requires_password:
        password_proof = None
    elif submitted_values["change_password"]:
        new_password = submitted_values["new_password"]
        if len(new_password) < 6:
            raise ValueError("Password ujian baru minimal 6 karakter.")
        password_proof = _password_hash(new_password)
    elif not password_proof:
        raise ValueError("Ujian ini belum memiliki password. Centang Ganti password ujian dan isi password baru.")

    update_data = {
        "title": submitted_values["title"].strip(),
        "subject": submitted_values["subject"].strip(),
        "className": submitted_values["class_name"].strip() or None,
        "instructions": submitted_values["instructions"].strip(),
        "durationMinutes": int(submitted_values["duration"]),
        "minimumDurationMinutes": min(int(submitted_values.get("minimum_duration", 70)), int(submitted_values["duration"])),
        "questionCount": int(existing.get("questionCount", 0) or 0),
        "startsAt": starts_at,
        "endsAt": ends_at,
        "requiresPassword": requires_password,
        "passwordProof": password_proof,
        "allowRetake": submitted_values["allow_retake"],
        "maxAttempts": 0 if submitted_values["allow_retake"] and submitted_values["unlimited"] else (int(submitted_values["max_attempts"]) if submitted_values["allow_retake"] else 1),
        "showScore": submitted_values["show_score"],
        "showAnswerSummary": submitted_values.get("show_answer_summary", False),
        "showAnswerKey": submitted_values.get("show_answer_key", False) and submitted_values.get("show_answer_summary", False),
        "requireKiosk": submitted_values["require_kiosk"],
        "isPublished": submitted_values["publish"],
        "updatedAt": firestore.SERVER_TIMESTAMP,
    }
    exam_ref = db.collection("exams").document(exam_id)
    current = exam_ref.get()
    if not current.exists:
        raise ValueError("Dokumen ujian tidak ditemukan di Firestore.")
    current_data = current.to_dict() or {}
    if current_data.get("schoolCode") != current_school_code():
        raise PermissionError("Ujian ini bukan milik sekolah pada akun Anda.")

    # set(..., merge=True) lebih toleran terhadap dokumen lama yang belum memiliki
    # sebagian field pengaturan, sementara field lain tetap dipertahankan.
    exam_ref.set(update_data, merge=True)

    # Pastikan server benar-benar menyimpan perubahan, bukan sekadar mengirim write.
    saved = exam_ref.get()
    saved_data = saved.to_dict() or {}
    if saved_data.get("title") != update_data["title"] or saved_data.get("subject") != update_data["subject"]:
        raise RuntimeError("Firestore tidak mengembalikan data pengaturan yang baru disimpan. Periksa izin Service Account dan log Streamlit.")
    if to_local_datetime(saved_data.get("startsAt")) != starts_at or to_local_datetime(saved_data.get("endsAt")) != ends_at:
        raise RuntimeError("Jadwal belum terkonfirmasi tersimpan di Firestore. Coba simpan kembali dan periksa Cloud Logs jika tetap gagal.")


def _edit_exam_settings(exam: dict) -> None:
    st.markdown("#### Edit informasi, tanggal, dan jam ujian")
    starts = to_local_datetime(exam.get("startsAt")) or (local_now() + timedelta(minutes=5))
    ends = to_local_datetime(exam.get("endsAt")) or (starts + timedelta(hours=2))
    allow_retake = bool(exam.get("allowRetake", False))
    max_attempts_value = int(exam.get("maxAttempts", 1) or 0)
    unlimited = allow_retake and max_attempts_value == 0

    with st.form(f"edit_exam_settings_{exam['id']}"):
        title = st.text_input("Judul ujian", value=safe_text(exam.get("title"), ""), key=f"edit_title_{exam['id']}")
        col1, col2 = st.columns(2)
        with col1:
            subject = st.text_input("Mata pelajaran", value=safe_text(exam.get("subject"), ""), key=f"edit_subject_{exam['id']}")
            class_name = st.text_input("Kelas sasaran", value=safe_text(exam.get("className"), ""), key=f"edit_class_{exam['id']}")
            duration = st.number_input("Durasi ujian (menit)", min_value=1, max_value=600, value=max(1, min(600, int(exam.get("durationMinutes", 120) or 120))), key=f"edit_duration_{exam['id']}")
            minimum_duration = st.number_input("Waktu minimal sebelum boleh mengumpulkan (menit)", min_value=0, max_value=int(duration), value=min(int(exam.get("minimumDurationMinutes", 70) or 0), int(duration)), key=f"edit_min_duration_{exam['id']}")
        with col2:
            start_date = st.date_input("Tanggal mulai", value=starts.date(), key=f"edit_start_date_{exam['id']}")
            start_time = st.time_input("Jam mulai", value=starts.time().replace(tzinfo=None, second=0, microsecond=0), key=f"edit_start_time_{exam['id']}")
            end_date = st.date_input("Tanggal berakhir", value=ends.date(), key=f"edit_end_date_{exam['id']}")
            end_time = st.time_input("Jam berakhir", value=ends.time().replace(tzinfo=None, second=0, microsecond=0), key=f"edit_end_time_{exam['id']}")
        instructions = st.text_area("Petunjuk ujian", value=safe_text(exam.get("instructions"), ""), height=90, key=f"edit_instructions_{exam['id']}")
        st.markdown("**Pengaturan peserta**")
        allow_retake_new = st.checkbox("Peserta boleh mengulang ujian", value=allow_retake, key=f"edit_allow_retake_{exam['id']}")
        unlimited_new = st.checkbox("Percobaan tanpa batas", value=unlimited, disabled=not allow_retake_new, key=f"edit_unlimited_{exam['id']}")
        default_max = max_attempts_value if 1 <= max_attempts_value <= 20 else 2
        max_attempts_new = st.number_input("Maksimal percobaan", min_value=1, max_value=20, value=default_max, disabled=(not allow_retake_new or unlimited_new), key=f"edit_max_attempts_{exam['id']}")
        show_score = st.checkbox("Tampilkan nilai setelah peserta submit", value=bool(exam.get("showScore", False)), help="Pada Firebase Spark, nilai dihitung saat guru/admin menekan tombol penilaian di tab Hasil. Setelah dinilai, nilai disinkronkan langsung ke APK siswa.", key=f"edit_show_score_{exam['id']}")
        show_answer_summary = st.checkbox("Tampilkan ringkasan soal dan jawaban peserta", value=bool(exam.get("showAnswerSummary", False)), key=f"edit_show_summary_{exam['id']}")
        show_answer_key = st.checkbox("Tampilkan kunci jawaban dan pembahasan setelah ujian", value=bool(exam.get("showAnswerKey", False)), disabled=not show_answer_summary, key=f"edit_show_key_{exam['id']}")
        require_kiosk = st.checkbox("Wajibkan Kiosk Mode", value=bool(exam.get("requireKiosk", False)), key=f"edit_require_kiosk_{exam['id']}")

        st.markdown("**Password ujian**")
        requires_password = st.checkbox("Wajib menggunakan password ujian", value=bool(exam.get("requiresPassword", False)), key=f"edit_requires_password_{exam['id']}")
        change_password = st.checkbox("Ganti password ujian", value=False, disabled=not requires_password, key=f"edit_change_password_{exam['id']}")
        new_password = st.text_input("Password baru (minimal 6 karakter)", type="password", disabled=(not requires_password or not change_password), key=f"edit_new_password_{exam['id']}")
        if exam.get("requiresPassword") and exam.get("passwordProof") and not change_password and requires_password:
            st.caption("Password lama akan dipertahankan. Panel tidak dapat menampilkan password lama karena yang tersimpan adalah hash.")

        st.markdown("**Status publikasi**")
        publish = st.checkbox("Publikasikan ujian", value=bool(exam.get("isPublished", False)), key=f"edit_publish_{exam['id']}")
        save = st.form_submit_button("Simpan perubahan pengaturan", type="primary", use_container_width=True)

    if save:
        if not title.strip() or not subject.strip():
            st.error("Judul dan mata pelajaran wajib diisi.")
            return
        values = {
            "title": title,
            "subject": subject,
            "class_name": class_name,
            "duration": duration,
            "minimum_duration": minimum_duration,
            "start_date": start_date,
            "start_time": start_time,
            "end_date": end_date,
            "end_time": end_time,
            "instructions": instructions,
            "allow_retake": allow_retake_new,
            "unlimited": unlimited_new,
            "max_attempts": max_attempts_new,
            "show_score": show_score,
            "show_answer_summary": show_answer_summary,
            "show_answer_key": show_answer_key,
            "require_kiosk": require_kiosk,
            "requires_password": requires_password,
            "change_password": change_password,
            "new_password": new_password,
            "publish": publish,
        }
        try:
            _save_exam_settings(exam["id"], exam, values)
            st.session_state["admin_exam_flash"] = "Pengaturan, jadwal, dan publikasi ujian berhasil disimpan dan diverifikasi di Firestore."
            st.rerun()
        except Exception as exc:
            st.error(f"Gagal memperbarui ujian: {exc}")


def _edit_single_question(exam_id: str, question: dict) -> None:
    """Editor JSON generik agar keenam jenis soal dapat diperbaiki dari web."""
    st.markdown("#### Edit soal dan kunci jawaban")
    question_id = question["id"]
    question_type = str(question.get("questionType", "single_choice"))
    uploaded_image = st.file_uploader(
        "Ganti gambar soal (PNG/JPG/JPEG)",
        type=["png", "jpg", "jpeg"],
        key=f"question_image_{exam_id}_{question_id}",
    )
    remove_image = st.checkbox(
        "Hapus gambar soal yang tersimpan",
        value=False,
        key=f"remove_question_image_{exam_id}_{question_id}",
    )
    if question.get("imageData") and not remove_image:
        try:
            st.image(
                base64.b64decode(question["imageData"].split(",", 1)[-1]),
                caption="Gambar soal saat ini",
                use_container_width=True,
            )
        except Exception:
            st.caption("Gambar tersimpan, tetapi pratinjau tidak tersedia.")

    editor_data = {
        "type": question_type,
        "topic": question.get("topic", ""),
        "prompt": question.get("prompt", ""),
        "points": question.get("points", 1),
        "grading_mode": question.get("gradingMode", "partial"),
        "difficulty": question.get("difficulty", 0),
        **({"options": question.get("options", {})} if question.get("options") else {}),
        **({"statements": question.get("statements", [])} if question.get("statements") else {}),
        **({"left_items": question.get("leftItems", [])} if question.get("leftItems") else {}),
        **({"right_items": question.get("rightItems", [])} if question.get("rightItems") else {}),
        **({"accepted_answers": question.get("acceptedAnswers", [])} if question.get("acceptedAnswers") else {}),
        **({"correct_answer": question.get("correctOption")} if question.get("correctOption") is not None else {}),
        **({"correct_options": question.get("correctOptions")} if question.get("correctOptions") is not None else {}),
        **({"correct_answers": question.get("correctAnswers")} if question.get("correctAnswers") is not None else {}),
        **({"correct_pairs": question.get("correctPairs")} if question.get("correctPairs") is not None else {}),
        "explanation": question.get("explanation", ""),
        **({"imageUrl": question.get("imageUrl")} if question.get("imageUrl") else {}),
    }
    st.caption(
        "Ubah struktur JSON sesuai jenis soal. Jenis: single_choice, multiple_choice, "
        "true_false, matching, short_answer, essay. Kunci tersimpan terpisah dari soal siswa."
    )
    with st.form(f"edit_question_{exam_id}_{question_id}"):
        raw_json = st.text_area(
            "Data soal dan kunci (JSON)",
            value=json.dumps(editor_data, ensure_ascii=False, indent=2),
            height=380,
            key=f"edit_json_{exam_id}_{question_id}",
        )
        save = st.form_submit_button(
            "Simpan perubahan soal",
            type="primary",
            use_container_width=True,
        )

    if not save:
        return

    try:
        parsed = json.loads(raw_json)
        if not isinstance(parsed, dict):
            raise ValueError("Data soal harus berupa object JSON.")
        normalized = normalize_exam({"title": "Editor", "questions": [parsed]})
        q = normalized["questions"][0]
        key = normalized["answer_keys"][0]
        exam_ref = db.collection("exams").document(exam_id)
        exam_snapshot = exam_ref.get()
        if not exam_snapshot.exists:
            raise ValueError("Dokumen ujian tidak ditemukan.")
        exam_data = exam_snapshot.to_dict() or {}
        if exam_data.get("schoolCode") != current_school_code():
            raise PermissionError("Ujian ini bukan milik sekolah pada akun Anda.")
        if exam_data.get("useIRT") is True:
            if q["question_type"] in {"short_answer", "essay"}:
                raise ValueError("Soal isian/essay tidak dapat menggunakan IRT Rasch 1PL.")
            if q["question_type"] != "single_choice" and q["grading_mode"] != "all_or_nothing":
                raise ValueError("Soal kompleks, benar/salah, dan menjodohkan pada IRT wajib memakai mode semua-benar.")
            if not isinstance(q.get("difficulty"), (int, float)):
                raise ValueError("Soal IRT wajib memiliki parameter difficulty yang sudah dikalibrasi.")
        if st.session_state.get("admin_profile", {}).get("role") == "teacher":
            allowed = {
                str(value).strip().casefold()
                for value in st.session_state["admin_profile"].get("subjects", [])
            }
            if str(exam_data.get("subject", "")).strip().casefold() not in allowed:
                raise PermissionError("Guru tidak memiliki akses ke mata pelajaran ujian ini.")

        question_data = {
            "ordinal": int(question["ordinal"]),
            "topic": q["topic"],
            "prompt": q["prompt"],
            "questionType": q["question_type"],
            "gradingMode": q["grading_mode"],
            "difficulty": q.get("difficulty", 0),
            "points": q["points"],
            **({"options": q["options"]} if "options" in q else {}),
            **({"statements": q["statements"]} if "statements" in q else {}),
            **({"leftItems": q["left_items"]} if "left_items" in q else {}),
            **({"rightItems": q["right_items"]} if "right_items" in q else {}),
            **({"acceptedAnswers": q["accepted_answers"]} if "accepted_answers" in q else {}),
            "updatedAt": firestore.SERVER_TIMESTAMP,
        }
        if uploaded_image is not None:
            image_bytes = uploaded_image.getvalue()
            if len(image_bytes) > 400_000:
                raise ValueError("Gambar terlalu besar. Maksimal 400 KB.")
            mime = "image/png" if uploaded_image.name.lower().endswith(".png") else "image/jpeg"
            question_data["imageData"] = f"data:{mime};base64," + base64.b64encode(image_bytes).decode("ascii")
            question_data["imageUrl"] = firestore.DELETE_FIELD
        elif remove_image:
            question_data["imageData"] = firestore.DELETE_FIELD
            question_data["imageUrl"] = firestore.DELETE_FIELD
        elif q.get("imageUrl"):
            if not str(q["imageUrl"]).startswith(("https://", "http://")):
                raise ValueError("URL gambar harus diawali https:// atau http://.")
            question_data["imageUrl"] = q["imageUrl"]
            question_data["imageData"] = firestore.DELETE_FIELD

        answer_data = {
            "questionType": key["question_type"],
            "explanation": key.get("explanation", ""),
            "updatedAt": firestore.SERVER_TIMESTAMP,
            **({"correctOption": key["correct_option"]} if "correct_option" in key else {}),
            **({"correctOptions": key["correct_options"]} if "correct_options" in key else {}),
            **({"correctAnswers": key["correct_answers"]} if "correct_answers" in key else {}),
            **({"correctPairs": key["correct_pairs"]} if "correct_pairs" in key else {}),
            **({"manualGrading": True} if key.get("manual_grading") else {}),
        }
        batch = db.batch()
        batch.set(exam_ref.collection("questions").document(question_id), question_data, merge=True)
        batch.set(exam_ref.collection("answerKeys").document(question_id), answer_data, merge=True)
        batch.commit()

        saved_q = exam_ref.collection("questions").document(question_id).get().to_dict() or {}
        saved_k = exam_ref.collection("answerKeys").document(question_id).get().to_dict() or {}
        if saved_q.get("prompt") != q["prompt"] or saved_k.get("questionType") != key["question_type"]:
            raise RuntimeError("Verifikasi perubahan soal di Firestore gagal.")
        st.session_state["admin_exam_flash"] = (
            f"Soal nomor {question['ordinal']} berhasil diperbarui dan diverifikasi."
        )
        st.rerun()
    except Exception as exc:
        st.error(f"Gagal menyimpan perubahan soal: {type(exc).__name__}: {exc}")


def _delete_documents_in_batches(references: list) -> None:
    """Hapus banyak dokumen menggunakan batch di bawah batas 500 operasi."""
    for start in range(0, len(references), 400):
        batch = db.batch()
        for reference in references[start:start + 400]:
            batch.delete(reference)
        batch.commit()


def _delete_exam_completely(exam_id: str) -> dict:
    """Hapus ujian, soal, kunci, percobaan, dan hasil terkait dari sekolah ini."""
    exam_ref = db.collection("exams").document(exam_id)
    exam_snapshot = exam_ref.get()
    if not exam_snapshot.exists:
        raise ValueError("Ujian tidak ditemukan.")
    exam_data = exam_snapshot.to_dict() or {}
    if exam_data.get("schoolCode") != current_school_code():
        raise PermissionError("Ujian ini bukan milik sekolah pada akun Anda.")

    related_refs = []
    for subcollection in ("questions", "answerKeys"):
        related_refs.extend(doc.reference for doc in exam_ref.collection(subcollection).stream())

    attempt_docs = list(db.collection("attempts").where("examId", "==", exam_id).stream())
    attempt_ids = []
    for doc in attempt_docs:
        attempt_data = doc.to_dict() or {}
        if attempt_data.get("schoolCode") == current_school_code():
            attempt_ids.append(doc.id)
            related_refs.append(doc.reference)
            related_refs.append(db.collection("attemptResults").document(doc.id))

    _delete_documents_in_batches(related_refs)
    exam_ref.delete()
    return {"questions_and_keys": len(related_refs) - (len(attempt_ids) * 2), "attempts": len(attempt_ids)}


def _delete_exam_ui(exam: dict) -> None:
    st.markdown("#### Hapus ujian")
    st.warning(
        "Penghapusan bersifat permanen. Dokumen ujian, seluruh soal, kunci jawaban, "
        "riwayat percobaan peserta, dan hasil nilai yang terkait akan ikut dihapus."
    )
    with st.form(f"delete_exam_{exam['id']}"):
        st.write(f"Untuk konfirmasi, ketik judul ujian persis: **{exam.get('title', '')}**")
        typed_title = st.text_input("Ketik ulang judul ujian")
        confirm = st.checkbox("Saya memahami bahwa seluruh riwayat pengerjaan ujian ini akan dihapus.")
        delete = st.form_submit_button("Hapus ujian secara permanen", type="secondary", use_container_width=True)
    if delete:
        if typed_title.strip() != str(exam.get("title", "")) or not confirm:
            st.error("Konfirmasi belum cocok. Judul harus sama persis dan kotak persetujuan wajib dicentang.")
            return
        try:
            deleted = _delete_exam_completely(exam["id"])
            st.success(
                f"Ujian dihapus. {deleted['questions_and_keys']} dokumen soal/kunci dan "
                f"{deleted['attempts']} percobaan terkait telah dihapus."
            )
            st.rerun()
        except Exception as exc:
            st.error(f"Gagal menghapus ujian: {exc}")


def exam_management() -> None:
    st.subheader("Kelola ujian yang sudah diunggah")
    st.caption("Semua ujian sekolah dapat dibuka dan diedit, termasuk ujian yang sudah berakhir. Pilih ujian lalu pilih nomor soal yang ingin diubah.")
    flash = st.session_state.pop("admin_exam_flash", None)
    if flash:
        st.success(flash)
    try:
        exams = fetch_school_exams()
    except Exception as exc:
        st.error(f"Gagal memuat daftar ujian: {exc}")
        return

    if not exams:
        st.info("Belum ada ujian di Firestore.")
        return

    search = st.text_input("Cari berdasarkan judul, mapel, atau kelas", key="exam_management_search")
    filtered = [
        exam for exam in exams
        if not search.strip() or search.lower() in " ".join([
            str(exam.get("title", "")), str(exam.get("subject", "")), str(exam.get("className", ""))
        ]).lower()
    ]
    st.markdown("#### Ringkasan semua ujian")
    st.dataframe([_format_exam_row(exam) for exam in filtered], use_container_width=True, hide_index=True)
    if not filtered:
        st.info("Tidak ada ujian yang cocok dengan pencarian.")
        return

    exam_ids = [exam["id"] for exam in filtered]
    selected_id = st.selectbox(
        "Pilih ujian untuk melihat dan mengelola detail",
        exam_ids,
        format_func=lambda exam_id: next(
            f"{next_exam.get('title', 'Tanpa judul')} | {next_exam.get('subject', '-')} | {exam_status(next_exam)}"
            for next_exam in filtered if next_exam["id"] == exam_id
        ),
        key="selected_exam_for_management",
    )
    selected_exam = next(exam for exam in filtered if exam["id"] == selected_id)
    if not _can_manage_exam(selected_exam):
        st.error("Akun tidak memiliki akses ke ujian pada sekolah ini.")
        return

    try:
        questions = load_exam_questions(selected_id)
    except Exception as exc:
        st.error(f"Gagal membaca detail soal: {exc}")
        return

    st.divider()
    export_normalized = {
        "title": selected_exam.get("title", "Ujian"),
        "subject": selected_exam.get("subject", "Umum"),
        "class_name": selected_exam.get("className", "Semua kelas"),
        "instructions": selected_exam.get("instructions", ""),
        "questions": [{k: q[k] for k in ("ordinal", "topic", "prompt", "options", "points", "imageData", "imageUrl") if k in q} for q in questions],
        "answer_keys": [{"ordinal": q["ordinal"], "correct_option": q["correctOption"], "explanation": q["explanation"]} for q in questions],
    }
    st.caption("Rumus LaTeX tetap berupa kode LaTeX pada berkas Word/PDF hasil ekspor. APK merendernya sebagai persamaan matematika.")
    export_cols = st.columns(3)
    export_cols[0].download_button("Unduh JSON", data=export_exam_json(export_normalized), file_name=f"{selected_exam['id']}.json", mime="application/json", use_container_width=True)
    try:
        export_cols[1].download_button("Unduh Word", data=export_exam_docx(export_normalized), file_name=f"{selected_exam['id']}.docx", mime="application/vnd.openxmlformats-officedocument.wordprocessingml.document", use_container_width=True)
        export_cols[2].download_button("Unduh PDF", data=export_exam_pdf(export_normalized), file_name=f"{selected_exam['id']}.pdf", mime="application/pdf", use_container_width=True)
    except Exception as exc:
        st.warning(f"Ekspor Word/PDF belum tersedia: {exc}")
    _render_exam_details(selected_exam, questions)
    st.divider()
    with st.expander("Edit informasi, jadwal, dan pengaturan ujian", expanded=False):
        if exam_status(selected_exam) == "Sudah berakhir":
            st.info("Ujian ini sudah melewati tanggal berakhir. Ubah tanggal dan jam mulai/berakhir di bawah, lalu aktifkan Publikasikan ujian untuk membuka sesi baru.")
        _edit_exam_settings(selected_exam)

    with st.expander(f"Edit soal ({len(questions)} soal tersedia)", expanded=False):
        if not questions:
            st.info("Tidak ada soal untuk diedit.")
        else:
            question_labels = {
                item["id"]: f"Soal {item['ordinal']:03d} — {safe_text(item['topic'], 'Tanpa topik')} — {item['prompt'][:85]}"
                for item in questions
            }
            selected_question_id = st.selectbox(
                "Pilih nomor soal",
                list(question_labels.keys()),
                format_func=lambda value: question_labels[value],
                key=f"selected_question_{selected_id}",
            )
            chosen_question = next(item for item in questions if item["id"] == selected_question_id)
            _edit_single_question(selected_id, chosen_question)

    if st.session_state["admin_profile"].get("role") in ("super_admin", "platform_admin"):
        with st.expander("Hapus ujian secara permanen", expanded=False):
            _delete_exam_ui(selected_exam)


# -----------------------------------------------------------------------------
# PEMANTAUAN LANGSUNG DAN PENGENDALIAN SESI
# -----------------------------------------------------------------------------


# -----------------------------------------------------------------------------
# PEMANTAUAN LANGSUNG DAN PENGENDALIAN SESI
# -----------------------------------------------------------------------------
@st.fragment(run_every="15s")
def live_monitor() -> None:
    st.subheader("Pemantauan siswa secara langsung")
    profile = st.session_state.get("admin_profile", {})
    now = local_now()
    try:
        attempts = []
        for doc in (
            db.collection("attempts")
            .where("schoolCode", "==", current_school_code())
            .where("status", "==", "in_progress")
            .stream()
        ):
            data = doc.to_dict() or {}
            if profile.get("role") == "teacher":
                allowed = {str(x).strip().casefold() for x in profile.get("subjects", [])}
                if str(data.get("subject", "")).strip().casefold() not in allowed:
                    continue
            data["_attempt_id"] = doc.id
            attempts.append(data)
    except Exception as exc:
        st.error(f"Gagal membaca sesi aktif: {exc}")
        return

    st.caption(
        f"Pembaruan saat halaman dimuat: {now.strftime('%d-%m-%Y %H:%M:%S WIB')}. "
        "Data log merupakan sinyal perangkat, bukan bukti pasti pelanggaran."
    )
    if st.button("Muat ulang pemantauan", key="refresh_live_monitor"):
        st.rerun()
    st.metric("Siswa sedang mengerjakan", len(attempts))
    try:
        access_docs = list(
            db.collection("accessLogs")
            .where("schoolCode", "==", current_school_code())
            .order_by("createdAt", direction=firestore.Query.DESCENDING)
            .stream()
        )
        if profile.get("role") == "teacher":
            visible_student_ids = {str(item.get("studentId", "")) for item in attempts}
            access_docs = [
                item for item in access_docs
                if str((item.to_dict() or {}).get("userId", "")) in visible_student_ids
            ]
        with st.expander("Riwayat IP publik dan perangkat (berdasarkan persetujuan siswa)", expanded=False):
            access_rows = []
            for access_doc in access_docs:
                item = access_doc.to_dict() or {}
                access_rows.append({
                    "Waktu (WIB)": display_datetime(item.get("createdAt")),
                    "Nama": item.get("userName", "-"),
                    "Kelas": item.get("className", "-"),
                    "IP publik": item.get("publicIp", "-"),
                    "Perkiraan lokasi": item.get("approxLocation", "-"),
                    "ISP": item.get("isp", "-"),
                    "Perangkat": " ".join(
                        part for part in [item.get("deviceManufacturer", ""), item.get("deviceModel", "")]
                        if part
                    ) or item.get("platform", "-"),
                    "Sistem operasi": item.get("androidRelease") or item.get("osVersion", "-"),
                })
            if access_rows:
                st.dataframe(access_rows, use_container_width=True, hide_index=True)
            else:
                st.info("Belum ada catatan IP/perangkat yang dapat ditampilkan.")
            st.caption("Lokasi merupakan perkiraan berbasis IP, bukan GPS. Catatan hanya dibuat setelah siswa menyetujui pemberitahuan di aplikasi.")
    except Exception as exc:
        st.warning(f"Riwayat IP/perangkat belum dapat dimuat: {exc}")

    if not attempts:
        st.info("Tidak ada siswa yang sedang mengerjakan ujian pada mapel yang dapat Anda akses.")
        return

    event_labels = {
        "question_open": "Membuka nomor soal",
        "question_duration": "Durasi mengerjakan soal",
        "heartbeat": "Sinyal aktif berkala",
        "app_resumed": "Kembali ke aplikasi",
        "app_inactive": "Aplikasi tidak aktif / kehilangan fokus",
        "app_background": "Aplikasi masuk latar belakang",
        "app_detached": "Aktivitas aplikasi terputus",
        "app_hidden": "Jendela aplikasi tersembunyi",
        "overlay_touch_detected": "Sentuhan terhalang overlay/jendela di atas aplikasi",
        "screen_capture_detected": "Sistem melaporkan screenshot",
        "student_submitted": "Siswa mengumpulkan ujian",
        "admin_force_ended": "Ujian dihentikan administrator",
    }
    risk_events = {
        "app_inactive", "app_background", "app_detached", "app_hidden",
        "overlay_touch_detected", "screen_capture_detected",
    }

    for attempt in attempts:
        attempt_id = attempt["_attempt_id"]
        deadline = to_local_datetime(attempt.get("deadlineAt"))
        remaining = max(0, int((deadline - now).total_seconds())) if deadline else 0
        minutes, seconds = divmod(remaining, 60)
        label = (
            f"{safe_text(attempt.get('studentName'))} | "
            f"{safe_text(attempt.get('className'))} | "
            f"{safe_text(attempt.get('subject'))}"
        )
        with st.expander(label, expanded=False):
            activity_ref = db.collection("attempts").document(attempt_id).collection("activity")
            all_events = list(
                activity_ref.order_by(
                    "createdAt", direction=firestore.Query.DESCENDING
                ).stream()
            )
            event_rows = [(doc.id, doc.to_dict() or {}) for doc in all_events]
            latest = event_rows[0][1] if event_rows else {}
            last_seen = to_local_datetime(latest.get("createdAt"))
            online = bool(last_seen and (now - last_seen).total_seconds() <= 65)
            flagged = [row for _, row in event_rows if row.get("eventType") in risk_events]

            c1, c2, c3, c4 = st.columns(4)
            c1.write(f"**Status:** {'ONLINE' if online else 'TIDAK ADA SINYAL'}")
            c2.write(f"**Ujian:** {safe_text(attempt.get('examTitle'))}")
            c3.write(f"**Soal aktif:** {safe_text(latest.get('questionOrdinal'), 'Belum tercatat')}")
            c4.write(f"**Sisa waktu:** {minutes:02d}:{seconds:02d}")
            st.write(f"**Mulai:** {display_datetime(attempt.get('startedAt'))}")
            st.write(f"**Terakhir tercatat:** {display_datetime(latest.get('createdAt'))}")
            st.write(f"**Pembuat soal:** {safe_text(attempt.get('createdByName'), 'Guru/Admin')}")
            st.write(f"**IP publik:** {safe_text(latest.get('publicIp'), 'Tidak tersedia dari Firestore Spark')}")
            st.write(f"**Perkiraan lokasi:** {safe_text(latest.get('approxLocation'), 'Belum tersedia')}")
            st.write(f"**ISP / jaringan:** {safe_text(latest.get('isp'))} / {safe_text(latest.get('networkOrganization'))}")
            device_label = " ".join(
                part for part in [latest.get("deviceManufacturer", ""), latest.get("deviceModel", "")]
                if part
            ) or safe_text(latest.get("platform"))
            st.write(f"**Perangkat:** {safe_text(device_label)}")
            st.write(f"**Sistem operasi:** {safe_text(latest.get('androidRelease') or latest.get('osVersion'))}")
            if latest.get("locationPrecision") == "approximate_ip":
                st.caption("Lokasi berasal dari geolokasi IP, bukan GPS. Wilayah dapat tidak akurat dan bukan bukti posisi fisik siswa.")
            if flagged:
                st.error(
                    f"INDIKASI PERLU DITINJAU: {len(flagged)} sinyal terdeteksi. "
                    "Ini bukan bukti pasti kecurangan; tinjau konteks dan waktu kejadiannya."
                )
            else:
                st.success("Belum ada sinyal berisiko yang tercatat.")

            if event_rows:
                rows = []
                chronological = list(reversed(event_rows))
                question_open_events = [
                    row for _, row in chronological
                    if row.get("eventType") == "question_open"
                ]
                duration_by_event = {}
                for index, event in enumerate(question_open_events[:-1]):
                    start_at = to_local_datetime(event.get("createdAt"))
                    end_at = to_local_datetime(question_open_events[index + 1].get("createdAt"))
                    if start_at and end_at:
                        duration_by_event[id(event)] = max(
                            0, int((end_at - start_at).total_seconds())
                        )
                for doc_id, event in event_rows:
                    event_type = str(event.get("eventType", "unknown"))
                    risk = event_type in risk_events
                    duration = duration_by_event.get(id(event))
                    rows.append({
                        "Waktu (WIB)": display_datetime(event.get("createdAt")),
                        "Aktivitas": event_labels.get(event_type, event_type),
                        "Indikasi": "PERLU DITINJAU" if risk else "-",
                        "Nomor soal": event.get("questionOrdinal") or "-",
                        "ID soal": event.get("questionId") or "-",
                        "Durasi pada soal": event.get("durationSeconds", duration),
                        "Status aplikasi": event.get("appLifecycleState") or "-",
                        "IP publik": event.get("publicIp") or "-",
                        "Perkiraan lokasi": event.get("approxLocation") or "-",
                        "ISP": event.get("isp") or "-",
                        "Perangkat": " ".join(
                            part for part in [event.get("deviceManufacturer", ""), event.get("deviceModel", "")]
                            if part
                        ) or event.get("platform") or "-",
                        "Sistem operasi": event.get("androidRelease") or event.get("osVersion") or "-",
                    })
                st.markdown("**Log aktivitas lengkap**")
                st.dataframe(rows, use_container_width=True, hide_index=True)
            else:
                st.info("Belum ada log aktivitas.")

            left, right = st.columns(2)
            with left:
                if st.button(
                    "Bersihkan seluruh log siswa ini",
                    key=f"clear_activity_{attempt_id}",
                    type="secondary",
                    use_container_width=True,
                ):
                    try:
                        _delete_documents_in_batches([doc.reference for doc in all_events])
                        st.success(f"{len(all_events)} log telah dibersihkan.")
                        st.rerun()
                    except Exception as exc:
                        st.error(f"Gagal membersihkan log: {exc}")
            with right:
                if st.button(
                    "Akhiri ujian siswa ini",
                    key=f"force_end_{attempt_id}",
                    type="primary",
                    use_container_width=True,
                ):
                    try:
                        db.collection("attempts").document(attempt_id).update({
                            "status": "force_ended",
                            "endedAt": firestore.SERVER_TIMESTAMP,
                            "endedBy": st.session_state["admin_user_id"],
                            "updatedAt": firestore.SERVER_TIMESTAMP,
                        })
                        activity_ref.add({
                            "attemptId": attempt_id,
                            "eventType": "admin_force_ended",
                            "questionId": attempt.get("activeQuestionId"),
                            "studentName": attempt.get("studentName", ""),
                            "className": attempt.get("className", ""),
                            "subject": attempt.get("subject", ""),
                            "examTitle": attempt.get("examTitle", ""),
                            "createdAt": firestore.SERVER_TIMESTAMP,
                            "adminUid": st.session_state["admin_user_id"],
                        })
                        st.success("Perintah penghentian dikirim. APK akan memberitahu siswa saat status tersinkron.")
                        st.rerun()
                    except Exception as exc:
                        st.error(f"Gagal mengakhiri ujian: {exc}")


# -----------------------------------------------------------------------------
# DASHBOARD / RINGKASAN
# -----------------------------------------------------------------------------
def overview() -> None:
    try:
        exams = fetch_school_exams()
        accounts = [doc.to_dict() or {} for doc in db.collection("users").where("schoolCode", "==", current_school_code()).stream()]
        attempts = [doc.to_dict() or {} for doc in db.collection("attempts").where("schoolCode", "==", current_school_code()).stream()]
    except Exception as exc:
        st.error(f"Gagal memuat dashboard: {exc}")
        return

    c1, c2, c3 = st.columns(3)
    c1.metric("Akun sekolah", len(accounts))
    c2.metric("Ujian", len(exams))
    c3.metric("Percobaan", len(attempts))
    st.subheader("Jadwal ujian sekolah")
    if exams:
        st.dataframe([_format_exam_row(exam) for exam in exams], use_container_width=True, hide_index=True)
        st.caption("Untuk melihat seluruh soal, mengubah jam/tanggal, mengedit kunci, atau menghapus ujian, buka tab Kelola Ujian.")
    else:
        st.info("Belum ada ujian yang dibuat.")


# -----------------------------------------------------------------------------
# HASIL UJIAN
# -----------------------------------------------------------------------------
def grade_submitted_attempt(attempt_ref, attempt_data: dict) -> dict:
    """Nilai objektif otomatis; isian/essay menunggu skor guru/admin."""
    exam_ref = db.collection("exams").document(attempt_data["examId"])
    exam_data = exam_ref.get().to_dict() or {}
    question_docs = list(exam_ref.collection("questions").order_by("ordinal").stream())
    key_docs = list(exam_ref.collection("answerKeys").stream())
    questions = []
    for doc in question_docs:
        item = doc.to_dict() or {}
        item["id"] = doc.id
        questions.append(item)
    answer_keys = {doc.id: doc.to_dict() or {} for doc in key_docs}
    previous = db.collection("attemptResults").document(attempt_ref.id).get()
    previous_data = previous.to_dict() or {}
    manual_grades = previous_data.get("manualGrades", {}) or {}

    result = grade_exam(
        questions=questions,
        answer_keys=answer_keys,
        answers=attempt_data.get("answers", {}) or {},
        manual_grades=manual_grades,
        use_irt=exam_data.get("useIRT") is True,
    )
    result["gradedAt"] = firestore.SERVER_TIMESTAMP
    result["manualGrades"] = manual_grades

    # Kunci jawaban hanya disalin ke proyeksi siswa bila pembuat ujian
    # mengizinkannya. Hasil admin tetap menyimpan rincian lengkap.
    show_summary = attempt_data.get("showAnswerSummary") is True
    show_key = (
        show_summary
        and attempt_data.get("showAnswerKey") is True
        and exam_data.get("showAnswerKey") is True
    )
    admin_summary = result.get("answerSummary", [])
    student_summary = []
    if show_summary:
        for source_row in admin_summary:
            row = dict(source_row)
            if not show_key:
                for protected in (
                    "correctOption", "correctOptions", "correctAnswers",
                    "correctPairs", "isCorrect", "explanation",
                ):
                    row.pop(protected, None)
            student_summary.append(row)

    db.collection("attemptResults").document(attempt_ref.id).set(result, merge=True)

    student_result = {
        "manualPending": bool(result.get("manualPending")),
        "updatedAt": firestore.SERVER_TIMESTAMP,
    }
    if attempt_data.get("showScore") is True and not result.get("manualPending"):
        student_result.update({
            "score": result["score"],
            "maxScore": result["maxScore"],
            "correctCount": result["correctCount"],
            "totalQuestions": result["totalQuestions"],
            "scoreSystem": result.get("scoreSystem", "normal"),
            **({"theta": result["theta"], "irtScaledScore": result["irtScaledScore"]} if "theta" in result else {}),
            "gradedAt": firestore.SERVER_TIMESTAMP,
        })
    if show_summary:
        student_result["answerSummary"] = student_summary

    student_result_ref = db.collection("attemptStudentResults").document(attempt_ref.id)
    if attempt_data.get("showScore") is True or show_summary:
        student_result_ref.set(student_result, merge=True)
    else:
        student_result_ref.delete()
    return result


# -----------------------------------------------------------------------------
# HASIL UJIAN, NILAI OTOMATIS, DAN KOREKSI MANUAL
# -----------------------------------------------------------------------------
def results_view() -> None:
    st.subheader("Hasil dan penilaian siswa")
    try:
        attempts = list(
            db.collection("attempts")
            .where("schoolCode", "==", current_school_code())
            .stream()
        )
        profile = st.session_state.get("admin_profile", {})
        if profile.get("role") == "teacher":
            allowed = {str(v).strip().casefold() for v in profile.get("subjects", [])}
            attempts = [
                doc for doc in attempts
                if str((doc.to_dict() or {}).get("subject", "")).strip().casefold() in allowed
            ]
        attempts = [
            doc for doc in attempts
            if (doc.to_dict() or {}).get("status") in {"submitted", "force_ended"}
        ]
        attempts.sort(
            key=lambda doc: to_local_datetime((doc.to_dict() or {}).get("submittedAt"))
            or to_local_datetime((doc.to_dict() or {}).get("startedAt"))
            or datetime.min.replace(tzinfo=TIMEZONE),
            reverse=True,
        )
        result_refs = [db.collection("attemptResults").document(doc.id) for doc in attempts]
        stored_results = {
            item.id: item.to_dict() or {}
            for item in db.get_all(result_refs)
            if item.exists
        }
    except Exception as exc:
        st.error(f"Gagal memuat hasil ujian: {exc}")
        return

    pending_count = sum(
        1 for doc in attempts
        if doc.id not in stored_results or stored_results[doc.id].get("manualPending") is True
    )
    top1, top2 = st.columns(2)
    top1.metric("Jawaban terkumpul", len(attempts))
    top2.metric("Menunggu penilaian / koreksi", pending_count)

    if pending_count and st.button(
        f"Nilai ulang {pending_count} hasil tertunda",
        type="primary",
        use_container_width=True,
    ):
        graded = 0
        errors = []
        for attempt_doc in attempts:
            current = stored_results.get(attempt_doc.id, {})
            if attempt_doc.id in stored_results and current.get("manualPending") is not True:
                continue
            try:
                grade_submitted_attempt(attempt_doc.reference, attempt_doc.to_dict() or {})
                graded += 1
            except Exception as exc:
                errors.append(f"{attempt_doc.id}: {exc}")
        st.success(f"{graded} hasil berhasil diproses.")
        for error in errors:
            st.error(error)
        st.rerun()

    rows = []
    for doc in attempts:
        data = doc.to_dict() or {}
        result_data = stored_results.get(doc.id, {})
        score_value = (
            "Menunggu koreksi manual"
            if result_data.get("manualPending") is True
            else result_data.get("score", "Belum dinilai")
        )
        rows.append({
            "Nama": data.get("studentName", "-"),
            "Nomor peserta": data.get("studentNumber", "-"),
            "Kelas": data.get("className", "-"),
            "Ujian": data.get("examTitle", "-"),
            "Mapel": data.get("subject", "-"),
            "Pembuat": data.get("createdByName", "-"),
            "Mulai (WIB)": display_datetime(data.get("startedAt")),
            "Dikumpulkan (WIB)": display_datetime(data.get("submittedAt")),
            "Status": data.get("status", "-"),
            "Nilai": score_value,
            "Skor maksimal": result_data.get("maxScore", "-"),
        })
    if rows:
        st.dataframe(rows, use_container_width=True, hide_index=True)
        buffer = io.StringIO()
        writer = csv.DictWriter(buffer, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
        st.download_button(
            "Unduh rekap CSV",
            data=buffer.getvalue().encode("utf-8-sig"),
            file_name="rekap_versatile_cbt.csv",
            mime="text/csv",
        )
    else:
        st.info("Belum ada hasil ujian yang dapat dinilai.")

    if not attempts:
        return

    labels = {
        doc.id: (
            f"{(doc.to_dict() or {}).get('studentName', 'Siswa')} | "
            f"{(doc.to_dict() or {}).get('className', '-')} | "
            f"{(doc.to_dict() or {}).get('examTitle', '-')}"
        )
        for doc in attempts
    }
    selected_id = st.selectbox(
        "Pilih siswa untuk melihat dan mengoreksi jawaban",
        list(labels),
        format_func=lambda value: labels[value],
        key="versatile_result_attempt",
    )
    selected_doc = next(doc for doc in attempts if doc.id == selected_id)
    selected_attempt = selected_doc.to_dict() or {}
    selected_result = stored_results.get(selected_id)
    if selected_result is None:
        st.info("Hasil belum diproses. Tekan tombol penilaian di atas.")
        return

    st.divider()
    st.markdown("#### Detail penilaian")
    if selected_result.get("scoreSystem") == "rasch_1pl":
        st.write(
            f"**IRT Rasch 1PL:** theta = {selected_result.get('theta', '-')}, "
            f"skor skala = {selected_result.get('irtScaledScore', '-')}/100"
        )
    if selected_result.get("manualPending") is True:
        st.warning("Masih ada jawaban isian singkat/essay yang harus dinilai secara manual.")
    else:
        st.metric(
            "Nilai",
            f"{selected_result.get('score', 0)} / {selected_result.get('maxScore', 0)}",
        )

    exam_ref = db.collection("exams").document(str(selected_attempt.get("examId", "")))
    question_docs = list(exam_ref.collection("questions").order_by("ordinal").stream())
    answer_keys = {
        item.id: item.to_dict() or {}
        for item in exam_ref.collection("answerKeys").stream()
    }
    questions = []
    for item in question_docs:
        question = item.to_dict() or {}
        question["id"] = item.id
        questions.append(question)

    answer_map = selected_attempt.get("answers", {}) or {}
    manual_grade_map = dict(selected_result.get("manualGrades", {}) or {})
    manual_questions = [
        question for question in questions
        if question.get("questionType") in {"short_answer", "essay"}
    ]

    for question in questions:
        qid = question["id"]
        qtype = question.get("questionType", "single_choice")
        answer = answer_map.get(qid)
        grade_row = next(
            (row for row in selected_result.get("answerSummary", []) if row.get("questionId") == qid),
            {},
        )
        with st.container(border=True):
            st.markdown(
                f"**Soal {question.get('ordinal', '-')} • {qtype.replace('_', ' ').title()}**"
            )
            st.write(question.get("prompt", ""))
            if qtype in {"single_choice", "multiple_choice"}:
                options = question.get("options", {}) or {}
                for letter, option in options.items():
                    st.write(f"{letter}. {option}")
            st.write(f"**Jawaban siswa:** {json.dumps(answer, ensure_ascii=False) if isinstance(answer, (dict, list)) else safe_text(answer, 'Belum dijawab')}")
            if qid in manual_grade_map:
                st.caption(
                    f"Nilai manual: {manual_grade_map[qid].get('score', '-')}/{question.get('points', 1)}"
                )
                if manual_grade_map[qid].get("feedback"):
                    st.caption(f"Catatan guru: {manual_grade_map[qid]['feedback']}")

    if manual_questions:
        st.divider()
        st.markdown("#### Koreksi jawaban isian dan essay")
        with st.form(f"manual_grading_{selected_id}"):
            pending_manual_values = {}
            for question in manual_questions:
                qid = question["id"]
                previous_grade = manual_grade_map.get(qid, {})
                weight = float(question.get("points", 1) or 1)
                st.markdown(f"**Soal {question.get('ordinal', '-')} • Maksimal {weight} poin**")
                st.write(question.get("prompt", ""))
                student_answer = answer_map.get(qid, "")
                st.text_area(
                    "Jawaban peserta",
                    value=str(student_answer or ""),
                    height=110,
                    disabled=True,
                    key=f"student_answer_{selected_id}_{qid}",
                )
                graded = st.checkbox(
                    "Tandai jawaban ini sudah dikoreksi",
                    value=previous_grade.get("score") is not None,
                    key=f"manual_graded_{selected_id}_{qid}",
                )
                earned = st.number_input(
                    "Poin yang diberikan",
                    min_value=0.0,
                    max_value=weight,
                    value=min(weight, max(0.0, float(previous_grade.get("score", 0) or 0))),
                    step=0.5,
                    key=f"manual_score_{selected_id}_{qid}",
                    disabled=not graded,
                )
                feedback = st.text_area(
                    "Catatan / umpan balik (opsional)",
                    value=str(previous_grade.get("feedback", "")),
                    key=f"manual_feedback_{selected_id}_{qid}",
                    disabled=not graded,
                )
                if graded:
                    pending_manual_values[qid] = {"score": float(earned), "feedback": feedback.strip()}
            save_manual = st.form_submit_button("Simpan koreksi dan hitung ulang nilai", type="primary")
        if save_manual:
            try:
                result_ref = db.collection("attemptResults").document(selected_id)
                result_ref.update({"manualGrades": pending_manual_values})
                refreshed_attempt = selected_doc.to_dict() or {}
                grade_submitted_attempt(selected_doc.reference, refreshed_attempt)
                st.success("Koreksi manual berhasil disimpan dan nilai dihitung ulang.")
                st.rerun()
            except Exception as exc:
                st.error(f"Gagal menyimpan koreksi manual: {exc}")


# -----------------------------------------------------------------------------
# IDENTITAS SEKOLAH / TENANT
# -----------------------------------------------------------------------------
def school_identity() -> None:
    profile = st.session_state.get("admin_profile", {})
    info = current_school_info()
    code = current_school_code()
    st.subheader("Identitas sekolah")
    st.caption(f"Kode sekolah: {code}")
    st.write("Identitas ini hanya mengubah nama dan logo yang ditampilkan. Data ujian, siswa, guru, dan hasil tetap dipisahkan menggunakan kode sekolah.")

    if profile.get("role") not in ("admin", "super_admin", "platform_admin"):
        st.info("Hanya Administrator yang dapat mengubah identitas ini.")
        st.write(f"**Nama sekolah:** {info.get('schoolName', 'Sekolah')}")
        st.write(f"**Tagline:** {info.get('tagline', 'Sistem Ujian Digital')}")
        if info.get("logoUrl"):
            st.image(info["logoUrl"], width=160)
        return

    with st.form("school_identity_form"):
        school_name = st.text_input("Nama sekolah / organisasi", value=info.get("schoolName", "Sekolah"), max_chars=100)
        short_name = st.text_input("Nama singkat", value=info.get("shortName", "Sekolah"), max_chars=40)
        tagline = st.text_input("Tagline", value=info.get("tagline", "Sistem Ujian Digital"), max_chars=120)
        logo_url = st.text_input("URL logo publik (opsional, HTTPS)", value=info.get("logoUrl", ""), max_chars=500)
        submitted = st.form_submit_button("Simpan identitas sekolah", type="primary")

    if submitted:
        if not school_name.strip():
            st.error("Nama sekolah wajib diisi.")
            return
        if logo_url.strip() and not logo_url.strip().lower().startswith("https://"):
            st.error("URL logo harus menggunakan HTTPS.")
            return
        db.collection("schools").document(code).set({
            "schoolCode": code,
            "schoolName": school_name.strip(),
            "shortName": short_name.strip() or school_name.strip(),
            "tagline": tagline.strip() or "Sistem Ujian Digital",
            "logoUrl": logo_url.strip(),
            "isActive": True,
            "updatedAt": firestore.SERVER_TIMESTAMP,
        }, merge=True)
        st.success("Identitas sekolah berhasil disimpan.")
        st.rerun()



# -----------------------------------------------------------------------------
# PENUGASAN, NOTIFIKASI, DAN RUANG DISKUSI
# -----------------------------------------------------------------------------
def _parse_target_classes(raw: str) -> list[str]:
    classes = list(dict.fromkeys(item.strip() for item in raw.split(",") if item.strip()))
    if not classes:
        raise ValueError("Isi minimal satu kelas tujuan, pisahkan dengan koma.")
    return classes


def _check_content_subject(subject: str) -> None:
    profile = st.session_state.get("admin_profile", {})
    if profile.get("role") == "teacher":
        allowed = {str(item).strip().casefold() for item in profile.get("subjects", [])}
        if subject.strip().casefold() not in allowed:
            raise PermissionError("Guru hanya dapat mengelola konten pada mapel yang ditugaskan.")
    elif profile.get("role") not in ("super_admin", "admin", "platform_admin"):
        raise PermissionError("Akun tidak memiliki hak mengelola konten.")


def communication_management() -> None:
    st.subheader("Penugasan, notifikasi, dan ruang diskusi")
    st.caption("Konten disimpan pada Firestore dan ditampilkan secara realtime pada aplikasi siswa.")
    profile = st.session_state.get("admin_profile", {})
    school_code = current_school_code()
    uid = st.session_state.get("admin_user_id", "")
    author_name = str(profile.get("fullName") or profile.get("email") or "Guru/Admin")

    assignment_tab, notification_tab, discussion_tab = st.tabs(
        ["Penugasan", "Notifikasi", "Ruang Diskusi"]
    )

    with assignment_tab:
        st.markdown("#### Buat penugasan")
        with st.form("create_assignment_form", clear_on_submit=True):
            assignment_title = st.text_input("Judul tugas")
            assignment_subject = st.text_input("Mata pelajaran")
            assignment_classes = st.text_input("Kelas tujuan", placeholder="X IPA 1, XI IPA 2")
            assignment_description = st.text_area("Petunjuk / deskripsi tugas")
            due_date = st.date_input("Tanggal tenggat", value=local_now().date() + timedelta(days=7))
            due_time = st.time_input("Jam tenggat", value=time(23, 59))
            max_attachment_size_mb = st.number_input(
                "Batas ukuran setiap lampiran (MB)", min_value=1, max_value=5,
                value=2, step=1, help="Maksimal 5 file per siswa. Format PDF, DOC, DOCX, JPG, JPEG, PNG."
            )
            assignment_submit = st.form_submit_button("Terbitkan tugas", use_container_width=True)
        if assignment_submit:
            try:
                if not assignment_title.strip() or not assignment_description.strip() or not assignment_subject.strip():
                    raise ValueError("Judul, mata pelajaran, dan deskripsi wajib diisi.")
                _check_content_subject(assignment_subject)
                classes = _parse_target_classes(assignment_classes)
                due_at = datetime.combine(due_date, due_time, tzinfo=TIMEZONE)
                db.collection("assignments").add({
                    "schoolCode": school_code,
                    "title": assignment_title.strip(),
                    "description": assignment_description.strip(),
                    "subject": assignment_subject.strip(),
                    "targetClasses": classes,
                    "dueAt": due_at.astimezone(timezone.utc),
                    "maxAttachmentSizeBytes": int(max_attachment_size_mb) * 1024 * 1024,
                    "maxAttachments": 5,
                    "allowedAttachmentTypes": ["pdf", "doc", "docx", "jpg", "jpeg", "png"],
                    "isPublished": True,
                    "createdBy": uid,
                    "createdByName": author_name,
                    "createdAt": firestore.SERVER_TIMESTAMP,
                    "updatedAt": firestore.SERVER_TIMESTAMP,
                })
                st.success("Penugasan berhasil diterbitkan.")
                st.rerun()
            except Exception as exc:
                st.error(f"Penugasan gagal dibuat: {exc}")

        st.markdown("#### Penugasan yang sudah diterbitkan")
        try:
            assignment_docs = list(
                db.collection("assignments").where("schoolCode", "==", school_code).stream()
            )
            if profile.get("role") == "teacher":
                permitted_subjects = {str(item).strip().casefold() for item in profile.get("subjects", [])}
                assignment_docs = [
                    item for item in assignment_docs
                    if str((item.to_dict() or {}).get("subject", "")).strip().casefold() in permitted_subjects
                ]
            if not assignment_docs:
                st.info("Belum ada penugasan.")
            for assignment_doc in assignment_docs:
                assignment = assignment_doc.to_dict() or {}
                with st.expander(
                    f"{safe_text(assignment.get('title'))} • {safe_text(assignment.get('subject'))}"
                ):
                    st.write(assignment.get("description", ""))
                    max_size_mb = (int(assignment.get("maxAttachmentSizeBytes", 2 * 1024 * 1024) or 0) / (1024 * 1024))
                    st.caption(
                        f"Kelas: {', '.join(assignment.get('targetClasses', []))} • "
                        f"Tenggat: {display_datetime(assignment.get('dueAt'))} • "
                        f"Lampiran: maksimal 5 file, {max_size_mb:g} MB per file"
                    )
                    submissions = list(
                        db.collection("assignmentSubmissions")
                        .where("assignmentId", "==", assignment_doc.id)
                        .stream()
                    )
                    st.write(f"Pengumpulan: {len(submissions)} siswa")
                    for submission_doc in submissions:
                        submission = submission_doc.to_dict() or {}
                        with st.expander(
                            f"{safe_text(submission.get('studentName'))} • {safe_text(submission.get('className'))}"
                        ):
                            st.text_area(
                                "Jawaban siswa",
                                value=str(submission.get("answerText", "")),
                                disabled=True,
                                key=f"assignment_answer_{submission_doc.id}",
                            )
                            attachments = submission.get("attachments", []) or []
                            if attachments:
                                st.markdown("**Lampiran siswa**")
                                for attachment in attachments:
                                    attachment_id = str(attachment.get("id", ""))
                                    if not attachment_id:
                                        continue
                                    try:
                                        chunk_docs = list(
                                            submission_doc.reference.collection("attachments")
                                            .document(attachment_id)
                                            .collection("chunks")
                                            .order_by("index")
                                            .stream()
                                        )
                                        file_bytes = decode_attachment_chunks([item.to_dict() or {} for item in chunk_docs])
                                        st.download_button(
                                            label=f"Unduh {attachment.get('name', 'lampiran')}",
                                            data=file_bytes,
                                            file_name=str(attachment.get("name", "lampiran")),
                                            mime=str(attachment.get("mimeType", "application/octet-stream")),
                                            key=f"assignment_attachment_{submission_doc.id}_{attachment_id}",
                                            use_container_width=True,
                                        )
                                    except Exception as attachment_error:
                                        st.warning(f"Lampiran {attachment.get('name', '')} tidak dapat dibuka: {attachment_error}")
                            with st.form(f"grade_assignment_{submission_doc.id}"):
                                grade_value = st.number_input(
                                    "Nilai",
                                    min_value=0.0,
                                    max_value=100.0,
                                    value=float(submission.get("grade", 0) or 0),
                                    key=f"assignment_grade_value_{submission_doc.id}",
                                )
                                feedback_value = st.text_area(
                                    "Umpan balik",
                                    value=str(submission.get("feedback", "")),
                                    key=f"assignment_feedback_{submission_doc.id}",
                                )
                                grade_submit = st.form_submit_button("Simpan penilaian")
                            if grade_submit:
                                try:
                                    _check_content_subject(str(assignment.get("subject", "")))
                                    submission_doc.reference.update({
                                        "grade": grade_value,
                                        "feedback": feedback_value.strip(),
                                        "gradedBy": uid,
                                        "gradedByName": author_name,
                                        "gradedAt": firestore.SERVER_TIMESTAMP,
                                        "status": "graded",
                                    })
                                    st.success("Penilaian tugas tersimpan.")
                                    st.rerun()
                                except Exception as exc:
                                    st.error(f"Penilaian gagal disimpan: {exc}")
        except Exception as exc:
            st.error(f"Tidak dapat memuat penugasan: {exc}")

    with notification_tab:
        st.markdown("#### Terbitkan notifikasi")
        with st.form("create_student_notification_form", clear_on_submit=True):
            notification_title = st.text_input("Judul notifikasi")
            notification_subject = st.text_input("Mata pelajaran")
            notification_classes = st.text_input("Kelas tujuan", placeholder="X IPA 1, XI IPA 2")
            notification_message = st.text_area("Isi notifikasi")
            notification_submit = st.form_submit_button("Kirim notifikasi", use_container_width=True)
        if notification_submit:
            try:
                if not notification_title.strip() or not notification_message.strip() or not notification_subject.strip():
                    raise ValueError("Judul, mapel, dan isi notifikasi wajib diisi.")
                _check_content_subject(notification_subject)
                db.collection("notifications").add({
                    "schoolCode": school_code,
                    "title": notification_title.strip(),
                    "message": notification_message.strip(),
                    "subject": notification_subject.strip(),
                    "targetClasses": _parse_target_classes(notification_classes),
                    "isPublished": True,
                    "createdBy": uid,
                    "createdByName": author_name,
                    "createdAt": firestore.SERVER_TIMESTAMP,
                })
                st.success("Notifikasi berhasil diterbitkan.")
                st.rerun()
            except Exception as exc:
                st.error(f"Notifikasi gagal diterbitkan: {exc}")

        try:
            notification_docs = list(
                db.collection("notifications").where("schoolCode", "==", school_code).stream()
            )
            if profile.get("role") == "teacher":
                permitted_subjects = {str(item).strip().casefold() for item in profile.get("subjects", [])}
                notification_docs = [
                    item for item in notification_docs
                    if str((item.to_dict() or {}).get("subject", "")).strip().casefold() in permitted_subjects
                ]
            for notification_doc in notification_docs:
                item = notification_doc.to_dict() or {}
                st.info(
                    f"**{safe_text(item.get('title'))}**\n\n{safe_text(item.get('message'), '')}\n\n"
                    f"Mapel: {safe_text(item.get('subject'))} • Kelas: {', '.join(item.get('targetClasses', []))}"
                )
        except Exception as exc:
            st.error(f"Tidak dapat memuat notifikasi: {exc}")

    with discussion_tab:
        st.markdown("#### Buat ruang diskusi")
        with st.form("create_discussion_room_form", clear_on_submit=True):
            room_title = st.text_input("Nama ruang diskusi")
            room_subject = st.text_input("Mata pelajaran")
            room_classes = st.text_input("Kelas peserta", placeholder="X IPA 1, XI IPA 2")
            room_description = st.text_area("Deskripsi / topik diskusi")
            room_submit = st.form_submit_button("Buat ruang diskusi", use_container_width=True)
        if room_submit:
            try:
                if not room_title.strip() or not room_description.strip() or not room_subject.strip():
                    raise ValueError("Nama, mapel, dan deskripsi ruang wajib diisi.")
                _check_content_subject(room_subject)
                db.collection("discussionRooms").add({
                    "schoolCode": school_code,
                    "title": room_title.strip(),
                    "description": room_description.strip(),
                    "subject": room_subject.strip(),
                    "targetClasses": _parse_target_classes(room_classes),
                    "isActive": True,
                    "createdBy": uid,
                    "createdByName": author_name,
                    "createdAt": firestore.SERVER_TIMESTAMP,
                    "updatedAt": firestore.SERVER_TIMESTAMP,
                })
                st.success("Ruang diskusi berhasil dibuat.")
                st.rerun()
            except Exception as exc:
                st.error(f"Ruang diskusi gagal dibuat: {exc}")

        try:
            rooms = list(
                db.collection("discussionRooms").where("schoolCode", "==", school_code).stream()
            )
            if profile.get("role") == "teacher":
                permitted_subjects = {str(item).strip().casefold() for item in profile.get("subjects", [])}
                rooms = [
                    item for item in rooms
                    if str((item.to_dict() or {}).get("subject", "")).strip().casefold() in permitted_subjects
                ]
            if not rooms:
                st.info("Belum ada ruang diskusi.")
            for room_doc in rooms:
                room = room_doc.to_dict() or {}
                with st.expander(f"{safe_text(room.get('title'))} • {safe_text(room.get('subject'))}"):
                    st.caption(
                        f"Kelas: {', '.join(room.get('targetClasses', []))} • "
                        f"Status: {'Aktif' if room.get('isActive', True) else 'Ditutup'}"
                    )
                    messages = list(
                        room_doc.reference.collection("messages")
                        .order_by("createdAt", direction=firestore.Query.DESCENDING)
                        .limit(100)
                        .stream()
                    )
                    if messages:
                        st.dataframe(
                            [{
                                "Waktu": display_datetime((message.to_dict() or {}).get("createdAt")),
                                "Pengirim": (message.to_dict() or {}).get("authorName", "-"),
                                "Pesan": (message.to_dict() or {}).get("message", ""),
                            } for message in reversed(messages)],
                            use_container_width=True,
                            hide_index=True,
                        )
                    else:
                        st.info("Belum ada pesan.")
                    with st.form(f"reply_discussion_{room_doc.id}", clear_on_submit=True):
                        reply_message = st.text_area("Balas sebagai guru/administrator", max_chars=2000)
                        reply_submit = st.form_submit_button("Kirim balasan")
                    if reply_submit:
                        try:
                            _check_content_subject(str(room.get("subject", "")))
                            if not reply_message.strip():
                                raise ValueError("Pesan tidak boleh kosong.")
                            room_doc.reference.collection("messages").add({
                                "schoolCode": school_code,
                                "authorId": uid,
                                "authorName": author_name,
                                "authorRole": profile.get("role", "teacher"),
                                "message": reply_message.strip(),
                                "createdAt": firestore.SERVER_TIMESTAMP,
                            })
                            st.success("Balasan berhasil dikirim.")
                            st.rerun()
                        except Exception as exc:
                            st.error(f"Balasan gagal dikirim: {exc}")
                    if st.button(
                        "Tutup ruang" if room.get("isActive", True) else "Aktifkan ruang",
                        key=f"toggle_room_{room_doc.id}",
                    ):
                        try:
                            _check_content_subject(str(room.get("subject", "")))
                            room_doc.reference.update({
                                "isActive": not room.get("isActive", True),
                                "updatedAt": firestore.SERVER_TIMESTAMP,
                            })
                            st.rerun()
                        except Exception as exc:
                            st.error(f"Status ruang gagal diperbarui: {exc}")
        except Exception as exc:
            st.error(f"Tidak dapat memuat ruang diskusi: {exc}")


# -----------------------------------------------------------------------------
# ADMINISTRATOR UTAMA: SEKOLAH DAN AKUN LINTAS TENANT
# -----------------------------------------------------------------------------
def platform_school_management() -> None:
    profile = st.session_state.get("admin_profile", {})
    if profile.get("role") != "platform_admin":
        st.error("Halaman ini hanya untuk Administrator Utama.")
        return
    st.subheader("Pengelolaan seluruh sekolah")
    st.caption("Administrator Utama dapat membuat sekolah, menentukan ID sekolah, dan membuat akun Administrator, Guru, serta Siswa.")
    with st.form("platform_create_school", clear_on_submit=True):
        code = st.text_input("ID / kode sekolah", max_chars=32, placeholder="Contoh: SMA001").strip().upper()
        name = st.text_input("Nama sekolah")
        short_name = st.text_input("Nama singkat (opsional)")
        tagline = st.text_input("Tagline", value="Sistem Ujian Digital")
        create = st.form_submit_button("Buat sekolah", type="primary", use_container_width=True)
    if create:
        if not re.fullmatch(r"[A-Z0-9_-]{3,32}", code) or not name.strip():
            st.error("ID sekolah harus 3-32 karakter dan nama sekolah wajib diisi.")
        elif db.collection("schools").document(code).get().exists:
            st.error("ID sekolah sudah digunakan.")
        else:
            db.collection("schools").document(code).set({
                "schoolCode": code,
                "schoolName": name.strip(),
                "shortName": short_name.strip() or name.strip(),
                "tagline": tagline.strip() or "Sistem Ujian Digital",
                "logoUrl": "",
                "isActive": True,
                "createdBy": st.session_state.get("admin_user_id"),
                "createdAt": firestore.SERVER_TIMESTAMP,
                "updatedAt": firestore.SERVER_TIMESTAMP,
            })
            st.success(f"Sekolah {name.strip()} ({code}) berhasil dibuat.")
            st.rerun()

    schools = list(db.collection("schools").order_by("schoolName").stream())
    st.markdown("#### Daftar sekolah")
    if schools:
        st.dataframe([
            {"ID Sekolah": doc.id, "Nama Sekolah": (doc.to_dict() or {}).get("schoolName", "Sekolah"),
             "Status": "Aktif" if (doc.to_dict() or {}).get("isActive", True) else "Nonaktif"}
            for doc in schools
        ], use_container_width=True, hide_index=True)
    else:
        st.info("Belum ada sekolah.")


# -----------------------------------------------------------------------------
# TAMPILAN UTAMA
# -----------------------------------------------------------------------------
if not is_logged_in():
    login_view()
else:
    profile = st.session_state["admin_profile"]
    role = profile.get("role")
    if role == "platform_admin":
        school_docs = list(db.collection("schools").order_by("schoolName").stream())
        school_map = {doc.id: str((doc.to_dict() or {}).get("schoolName") or doc.id) for doc in school_docs}
        with st.sidebar:
            st.write(f"**{display_person_name(profile.get('fullName'), role)}**")
            st.caption(display_role_name(role).upper())
            st.caption(profile.get("email", ""))
            if school_map:
                current_code = st.session_state.get("platform_active_school_code") or profile.get("schoolCode")
                if current_code not in school_map:
                    current_code = next(iter(school_map))
                st.session_state["platform_active_school_code"] = st.selectbox(
                    "Sekolah aktif",
                    list(school_map),
                    index=list(school_map).index(current_code),
                    format_func=lambda code: f"{code} • {school_map[code]}",
                    key="platform_school_selector",
                )
            if st.button("Keluar", use_container_width=True):
                st.session_state.clear()
                st.rerun()
        if not school_map:
            st.title("Versatile CBT • Administrator Utama")
            platform_school_management()
        else:
            school_info = current_school_info()
            st.title("Versatile CBT")
            st.caption(f"Panel Administrator Utama • {school_info.get('schoolName', 'Sekolah')} • Kode {current_school_code()} • Firebase Spark")
            tab_overview, tab_monitor, tab_accounts, tab_create, tab_manage, tab_results, tab_communication, tab_identity, tab_schools = st.tabs(
                ["Dashboard", "Pantau Siswa", "Akun", "Buat Ujian", "Kelola Ujian", "Hasil", "Tugas & Komunikasi", "Identitas Sekolah", "Kelola Semua Sekolah"]
            )
            with tab_overview:
                overview()
            with tab_monitor:
                live_monitor()
            with tab_accounts:
                account_list()
            with tab_create:
                exam_creation()
            with tab_manage:
                exam_management()
            with tab_results:
                results_view()
            with tab_communication:
                communication_management()
            with tab_identity:
                school_identity()
            with tab_schools:
                platform_school_management()
    else:
        school_info = current_school_info()
        st.title("Versatile CBT")
        role_label = display_role_name(profile.get("role"))
        st.caption(f"Panel {role_label} • {school_info.get('schoolName', 'Sekolah')} • Kode {current_school_code()} • Firebase Spark")
        with st.sidebar:
            st.write(f"**{display_person_name(profile.get('fullName'), profile.get('role'))}**")
            st.caption(display_role_name(profile.get("role")).upper())
            st.caption(f"{profile.get('email', '')}")
            if st.button("Keluar", use_container_width=True):
                st.session_state.clear()
                st.rerun()

        tab_overview, tab_monitor, tab_accounts, tab_create, tab_manage, tab_results, tab_communication, tab_identity = st.tabs(
            ["Dashboard", "Pantau Siswa", "Akun", "Buat Ujian", "Kelola Ujian", "Hasil", "Tugas & Komunikasi", "Identitas Sekolah"]
        )
        with tab_overview:
            overview()
        with tab_monitor:
            live_monitor()
        with tab_accounts:
            if profile.get("role") in ("admin", "super_admin"):
                account_list()
            else:
                st.info("Pengelolaan akun hanya tersedia untuk Administrator.")
        with tab_create:
            exam_creation()
        with tab_manage:
            exam_management()
        with tab_results:
            results_view()
        with tab_communication:
            communication_management()
        with tab_identity:
            school_identity()
