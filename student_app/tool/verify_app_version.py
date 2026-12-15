from pathlib import Path
import os
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
repository = root.parent
pubspec = (root / "pubspec.yaml").read_text(encoding="utf-8")
version_source = (root / "lib" / "app_version.dart").read_text(encoding="utf-8")

pubspec_match = re.search(
    r"(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$",
    pubspec,
)
name_match = re.search(
    r"static const String versionName = '([^']+)';", version_source
)
build_match = re.search(
    r"static const int buildNumber = ([0-9]+);", version_source
)

if not (pubspec_match and name_match and build_match):
    print("Konfigurasi versi tidak terbaca.", file=sys.stderr)
    raise SystemExit(1)

pubspec_name, pubspec_build = pubspec_match.groups()
app_name = name_match.group(1)
app_build = build_match.group(1)

if pubspec_name != app_name or pubspec_build != app_build:
    print(
        "Versi pubspec.yaml harus sama dengan lib/app_version.dart: "
        f"pubspec={pubspec_name}+{pubspec_build}, "
        f"app={app_name}+{app_build}",
        file=sys.stderr,
    )
    raise SystemExit(1)

# Pada push, setiap perubahan yang menyentuh kode/aset/native app harus
# menaikkan build number. Workflow manual hanya memvalidasi konsistensi.
require_bump = os.environ.get("REQUIRE_VERSION_BUMP", "false").lower() == "true"
base_sha = os.environ.get("VERSION_BASE_SHA", "")
if require_bump and base_sha and set(base_sha) != {"0"}:
    try:
        previous_pubspec = subprocess.check_output(
            ["git", "show", f"{base_sha}:student_app/pubspec.yaml"],
            cwd=repository,
            text=True,
            stderr=subprocess.DEVNULL,
        )
        changed_files = subprocess.check_output(
            ["git", "diff", "--name-only", base_sha, "HEAD"],
            cwd=repository,
            text=True,
        ).splitlines()
    except (subprocess.CalledProcessError, FileNotFoundError):
        print(
            "Tidak dapat membaca versi commit sebelumnya; "
            "pemeriksaan kenaikan build dilewati.",
            file=sys.stderr,
        )
        changed_files = []
        previous_pubspec = ""

    app_changed = any(path.startswith("student_app/") for path in changed_files)
    previous_match = re.search(
        r"(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$",
        previous_pubspec,
    )

    if app_changed and previous_match:
        previous_name, previous_build_text = previous_match.groups()
        previous_build = int(previous_build_text)
        current_build = int(pubspec_build)
        if current_build <= previous_build:
            print(
                "Perubahan aplikasi terdeteksi, tetapi build number tidak naik. "
                f"Versi sebelumnya {previous_name}+{previous_build}; "
                f"versi sekarang {pubspec_name}+{current_build}.",
                file=sys.stderr,
            )
            raise SystemExit(1)

print(f"Versi aplikasi konsisten: {app_name}+{build_match.group(1)}")
