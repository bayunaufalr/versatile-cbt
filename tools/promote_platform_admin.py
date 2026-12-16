"""Promosikan akun Administrator sekolah yang sudah ada menjadi Administrator Utama.

Jalankan satu kali setelah menyiapkan Service Account:
  python tools/promote_platform_admin.py admin@contoh.sch.id
"""
from __future__ import annotations

import argparse
import tomllib
from pathlib import Path

import firebase_admin
from firebase_admin import auth, credentials, firestore


def main() -> None:
    parser = argparse.ArgumentParser(description="Promosikan akun menjadi Administrator Utama Versatile CBT.")
    parser.add_argument("email", help="Email akun Administrator yang sudah ada di Firebase Authentication")
    args = parser.parse_args()

    project_root = Path(__file__).resolve().parents[1]
    secrets_path = project_root / "admin_panel" / ".streamlit" / "secrets.toml"
    if not secrets_path.is_file():
        raise SystemExit(f"File secrets tidak ditemukan: {secrets_path}")
    with secrets_path.open("rb") as handle:
        settings = tomllib.load(handle)

    project_id = str(settings.get("FIREBASE_PROJECT_ID", "")).strip()
    service_path = str(settings.get("FIREBASE_SERVICE_ACCOUNT_PATH", "")).strip()
    service_json = str(settings.get("FIREBASE_SERVICE_ACCOUNT_JSON", "")).strip()
    if not project_id:
        raise SystemExit("FIREBASE_PROJECT_ID belum diisi.")
    if service_json:
        import json
        service_info = json.loads(service_json)
        if service_info.get("project_id") != project_id:
            raise SystemExit("Project ID Service Account tidak cocok dengan FIREBASE_PROJECT_ID.")
        credential = credentials.Certificate(service_info)
    elif service_path:
        resolved = (project_root / "admin_panel" / service_path).resolve()
        if not resolved.is_file():
            raise SystemExit(f"Service Account tidak ditemukan: {resolved}")
        credential = credentials.Certificate(str(resolved))
        if credential.project_id != project_id:
            raise SystemExit("Project ID Service Account tidak cocok dengan FIREBASE_PROJECT_ID.")
    else:
        raise SystemExit("Service Account belum dikonfigurasi pada secrets.toml.")

    if not firebase_admin._apps:
        firebase_admin.initialize_app(credential, {"projectId": project_id})

    user = auth.get_user_by_email(args.email.strip().lower())
    db = firestore.client()
    profile_ref = db.collection("users").document(user.uid)
    snapshot = profile_ref.get()
    if not snapshot.exists:
        raise SystemExit("Profil Firestore akun ini belum ada. Tidak ada perubahan dilakukan.")
    profile = snapshot.to_dict() or {}
    current_role = str(profile.get("role", ""))
    if current_role not in {"admin", "super_admin", "platform_admin"}:
        raise SystemExit(f"Role {current_role!r} tidak dapat dipromosikan. Gunakan akun Administrator.")

    profile_ref.update({
        "role": "platform_admin",
        "platformAdmin": True,
        "updatedAt": firestore.SERVER_TIMESTAMP,
    })
    auth.set_custom_user_claims(user.uid, {"role": "platform_admin", "platformAdmin": True})
    school_code = str(profile.get("schoolCode") or "-" )
    print("Akun berhasil dipromosikan menjadi Administrator Utama.")
    print(f"Email: {user.email}")
    print(f"UID: {user.uid}")
    print(f"Sekolah asal yang dipertahankan: {school_code}")
    print("Akun kini dapat memilih dan mengelola seluruh sekolah aktif.")


if __name__ == "__main__":
    main()
