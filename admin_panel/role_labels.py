def display_role_name(role: str | None) -> str:
    """Mengubah kode role internal menjadi label yang tampil di antarmuka."""
    return {
        "super_admin": "Administrator",
        "admin": "Administrator",
        "platform_admin": "Administrator Utama",
        "teacher": "Guru",
        "student": "Siswa",
    }.get(str(role or ""), "Pengguna")


def display_person_name(name: str | None, role: str | None) -> str:
    """Mengubah nama default lama, tanpa mengganti nama asli pengguna."""
    normalized = str(name or "").strip()
    if normalized.casefold() == "super admin":
        return "Administrator Utama" if str(role or "") == "platform_admin" else "Administrator"
    return normalized or display_role_name(role)
