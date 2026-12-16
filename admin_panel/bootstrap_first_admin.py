"""Menyiapkan Administrator Utama pertama untuk seluruh tenant Versatile CBT.

Akun harus lebih dahulu dibuat pada Firebase Authentication. Skrip ini
kemudian membuat profil users/{uid} dan schools/{schoolCode}.

Contoh:
  python bootstrap_first_admin.py admin@sekolah.sch.id --school-code SMK001 --school-name "SMK Contoh"
"""
from __future__ import annotations

import argparse
import json
import re
import tomllib
from pathlib import Path

import firebase_admin
from firebase_admin import auth, credentials, firestore


def load_settings(settings_path: Path) -> dict:
    if not settings_path.exists():
        raise SystemExit(f"File secrets tidak ditemukan: {settings_path}")
    with settings_path.open("rb") as handle:
        return tomllib.load(handle)


def initialize_firebase(settings: dict) -> None:
    project_id = str(settings.get("FIREBASE_PROJECT_ID", "")).strip()
    if not project_id:
        raise SystemExit("FIREBASE_PROJECT_ID belum diisi pada secrets.toml.")

    service_json = str(settings.get("FIREBASE_SERVICE_ACCOUNT_JSON", "")).strip()
    service_path = str(settings.get("FIREBASE_SERVICE_ACCOUNT_PATH", "")).strip()
    if service_json:
        try:
            account_info = json.loads(service_json)
        except json.JSONDecodeError as exc:
            raise SystemExit(f"FIREBASE_SERVICE_ACCOUNT_JSON tidak valid: {exc}") from exc
        if account_info.get("project_id") != project_id:
            raise SystemExit("Project ID Service Account tidak sesuai.")
        credential = credentials.Certificate(account_info)
    elif service_path:
        path = Path(__file__).resolve().parent / service_path
        if not path.exists():
            raise SystemExit(f"File Service Account tidak ditemukan: {path}")
        credential = credentials.Certificate(str(path))
    else:
        raise SystemExit("Isi FIREBASE_SERVICE_ACCOUNT_PATH atau FIREBASE_SERVICE_ACCOUNT_JSON.")

    if not firebase_admin._apps:
        firebase_admin.initialize_app(credential, {"projectId": project_id})


def main() -> None:
    parser = argparse.ArgumentParser(description="Provision Administrator Versatile CBT untuk satu sekolah.")
    parser.add_argument("email", nargs="?", help="Email akun yang sudah dibuat di Firebase Authentication")
    parser.add_argument("--school-code", help="Kode unik sekolah, 3-32 karakter: huruf, angka, _ atau -")
    parser.add_argument("--school-name", help="Nama sekolah yang akan ditampilkan")
    args = parser.parse_args()

    email = (args.email or input("Email admin Firebase: ")).strip().lower()
    school_code = (args.school_code or input("Kode sekolah (unik): ")).strip().upper()
    school_name = (args.school_name or input("Nama sekolah: ")).strip()
    if not email or "@" not in email:
        raise SystemExit("Email administrator tidak valid.")
    if not re.fullmatch(r"[A-Za-z0-9_-]{3,32}", school_code):
        raise SystemExit("Kode sekolah harus 3-32 karakter dan hanya berisi huruf, angka, _ atau -.")
    if not school_name:
        raise SystemExit("Nama sekolah wajib diisi.")

    settings_path = Path(__file__).parent / ".streamlit" / "secrets.toml"
    settings = load_settings(settings_path)
    initialize_firebase(settings)

    user = auth.get_user_by_email(email)
    db = firestore.client()
    user_ref = db.collection("users").document(user.uid)
    existing_profile = user_ref.get()
    if existing_profile.exists:
        existing_school = str((existing_profile.to_dict() or {}).get("schoolCode") or "").strip().upper()
        if existing_school and existing_school != school_code:
            raise SystemExit(
                "Akun tersebut sudah terdaftar pada sekolah lain. "
                "Gunakan akun Firebase berbeda untuk sekolah baru."
            )
    school_ref = db.collection("schools").document(school_code)
    school_ref.set({
        "schoolCode": school_code,
        "schoolName": school_name,
        "shortName": school_name,
        "tagline": "Sistem Ujian Digital",
        "logoUrl": "",
        "isActive": True,
        "updatedAt": firestore.SERVER_TIMESTAMP,
    }, merge=True)
    user_ref.set({
        "schoolCode": school_code,
        "role": "platform_admin",
        "platformAdmin": True,
        "email": email,
        "username": email,
        "fullName": user.display_name or "Administrator",
        "studentNumber": None,
        "className": None,
        "subjects": [],
        "kioskEnabled": False,
        "createdAt": firestore.SERVER_TIMESTAMP,
    }, merge=True)
    auth.set_custom_user_claims(user.uid, {"role": "platform_admin", "platformAdmin": True})
    print(f"Administrator Utama berhasil disiapkan untuk {school_name} ({school_code}). UID: {user.uid}")


if __name__ == "__main__":
    main()
