"""Utilitas lampiran tugas yang disimpan sebagai potongan dokumen Firestore."""
from __future__ import annotations

import base64
import uuid
from pathlib import PurePath

ALLOWED_EXTENSIONS = {"pdf", "doc", "docx", "jpg", "jpeg", "png"}
CHUNK_BYTES = 450_000
MAX_FILE_BYTES = 5 * 1024 * 1024
MAX_FILES = 5


def encode_attachment(filename: str, content: bytes) -> tuple[dict, list[dict]]:
    """Validasi dan pecah satu file menjadi potongan base64 di bawah 1 MiB/dokumen."""
    extension = PurePath(filename).suffix.lower().lstrip(".")
    if extension not in ALLOWED_EXTENSIONS:
        raise ValueError("Format file harus PDF, DOC, DOCX, JPG, JPEG, atau PNG.")
    if not content:
        raise ValueError("File kosong tidak dapat diunggah.")
    if len(content) > MAX_FILE_BYTES:
        raise ValueError("Ukuran file melebihi batas maksimum 5 MB.")
    attachment_id = uuid.uuid4().hex
    chunks = [
        {"index": index, "data": base64.b64encode(content[start:start + CHUNK_BYTES]).decode("ascii")}
        for index, start in enumerate(range(0, len(content), CHUNK_BYTES))
    ]
    metadata = {
        "id": attachment_id,
        "name": PurePath(filename).name,
        "extension": extension,
        "sizeBytes": len(content),
        "chunkCount": len(chunks),
    }
    return metadata, chunks


def decode_attachment_chunks(chunks: list[dict]) -> bytes:
    """Gabungkan potongan yang sudah diurutkan berdasarkan indeks."""
    ordered = sorted(chunks, key=lambda item: int(item.get("index", -1)))
    if not ordered or [int(item.get("index", -1)) for item in ordered] != list(range(len(ordered))):
        raise ValueError("Potongan lampiran tidak lengkap.")
    return b"".join(base64.b64decode(item["data"], validate=True) for item in ordered)
