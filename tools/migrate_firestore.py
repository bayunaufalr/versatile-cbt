#!/usr/bin/env python3
"""Salin data satu sekolah dari Firebase lama ke Firebase Versatile CBT baru.

Firebase Authentication tidak dapat diekspor beserta password teks biasa.
Script ini memindahkan dokumen Firestore dan subkoleksinya, bukan akun login.
"""
from __future__ import annotations

import argparse
import copy
import json
import re
from pathlib import Path
from typing import Any

import firebase_admin
from firebase_admin import credentials, firestore


def transform(value: Any, old_code: str, new_code: str) -> Any:
    if isinstance(value, dict):
        result = {}
        for key, child in value.items():
            if key == "schoolCode" and child == old_code:
                result[key] = new_code
            elif key in {"schoolName", "shortName", "school_name"} and isinstance(child, str):
                result[key] = "Versatile CBT" if re.search(r"(?i)" + "wa" + "tes", child) else transform(child, old_code, new_code)
            elif key in {"tagline", "schoolTagline", "school_tagline"} and isinstance(child, str):
                result[key] = "Sistem Ujian Digital" if re.search(r"(?i)" + "wa" + "tes", child) else transform(child, old_code, new_code)
            else:
                result[key] = transform(child, old_code, new_code)
        return result
    if isinstance(value, list):
        return [transform(item, old_code, new_code) for item in value]
    if isinstance(value, str):
        # Hapus sisa nama produk lama dari teks konfigurasi/data sekolah.
        value = re.sub(r"(?i)" + "wa" + "tes", "Versatile CBT", value)
        return value.replace(old_code, new_code)
    return copy.deepcopy(value)


def copy_document(source_ref, target_ref, old_code: str, new_code: str, dry_run: bool) -> int:
    snapshot = source_ref.get()
    if not snapshot.exists:
        return 0
    payload = transform(snapshot.to_dict() or {}, old_code, new_code)
    if not dry_run:
        target_ref.set(payload, merge=True)

    copied = 1
    for source_collection in source_ref.collections():
        target_collection = target_ref.collection(source_collection.id)
        for child in source_collection.stream():
            copied += copy_document(
                child.reference,
                target_collection.document(child.id),
                old_code,
                new_code,
                dry_run,
            )
    return copied


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Migrasi satu tenant Firestore ke Firebase Project Versatile CBT."
    )
    parser.add_argument("--source-service-account", required=True, type=Path)
    parser.add_argument("--target-service-account", required=True, type=Path)
    parser.add_argument("--source-school-code", required=True)
    parser.add_argument("--target-school-code", required=True)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    for credential_path in (args.source_service_account, args.target_service_account):
        if not credential_path.is_file():
            parser.error(f"File kredensial tidak ditemukan: {credential_path}")

    source_credential = credentials.Certificate(str(args.source_service_account))
    target_credential = credentials.Certificate(str(args.target_service_account))
    source_app = firebase_admin.initialize_app(
        source_credential, name="versatile_migration_source"
    )
    target_app = firebase_admin.initialize_app(
        target_credential, name="versatile_migration_target"
    )
    source_db = firestore.client(app=source_app)
    target_db = firestore.client(app=target_app)

    source_project = source_credential.project_id
    target_project = target_credential.project_id
    if not source_project or not target_project or source_project == target_project:
        parser.error("Source dan target harus dua Firebase Project berbeda.")

    print(f"Source project : {source_project}")
    print(f"Target project : {target_project}")
    print(f"School code    : {args.source_school_code} -> {args.target_school_code}")
    print(f"Mode           : {'DRY RUN' if args.dry_run else 'COPY DATA'}")
    print("Target tidak dihapus; dokumen yang sudah ada akan di-merge.")

    school_source = source_db.collection("schools").document(args.source_school_code)
    school_target = target_db.collection("schools").document(args.target_school_code)
    copied = {
        "schools": copy_document(
            school_source,
            school_target,
            args.source_school_code,
            args.target_school_code,
            args.dry_run,
        )
    }

    attempt_ids: list[str] = []
    for collection_name in ("users", "exams", "attempts"):
        count = 0
        for snapshot in source_db.collection(collection_name).where(
            "schoolCode", "==", args.source_school_code
        ).stream():
            if collection_name == "attempts":
                attempt_ids.append(snapshot.id)
            count += copy_document(
                snapshot.reference,
                target_db.collection(collection_name).document(snapshot.id),
                args.source_school_code,
                args.target_school_code,
                args.dry_run,
            )
        copied[collection_name] = count

    for collection_name in ("attemptResults", "attemptStudentResults"):
        count = 0
        for attempt_id in attempt_ids:
            count += copy_document(
                source_db.collection(collection_name).document(attempt_id),
                target_db.collection(collection_name).document(attempt_id),
                args.source_school_code,
                args.target_school_code,
                args.dry_run,
            )
        copied[collection_name] = count

    version_config_path = Path(__file__).resolve().parents[1] / "firestore.version-config.json"
    version_payload = json.loads(version_config_path.read_text(encoding="utf-8"))
    if not args.dry_run:
        target_db.collection("appConfig").document("version").set(version_payload)

    print("\nRingkasan dokumen:")
    for name, count in copied.items():
        print(f"  {name}: {count}")
    print(f"  appConfig/version: {'dry-run' if args.dry_run else 'updated'}")
    print("\nPENTING: akun Firebase Authentication tidak dipindahkan.")
    print("Buat ulang akun siswa/guru/admin atau gunakan proses impor resmi.")
    print("Verifikasi jumlah data, UID, dan akses sebelum peserta memakai aplikasi baru.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
