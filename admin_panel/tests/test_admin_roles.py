from role_labels import display_person_name, display_role_name


def test_super_admin_is_displayed_as_administrator():
    assert display_role_name("super_admin") == "Administrator"


def test_legacy_admin_is_displayed_as_administrator():
    assert display_role_name("admin") == "Administrator"


def test_teacher_and_student_labels_are_localized():
    assert display_role_name("teacher") == "Guru"
    assert display_role_name("student") == "Siswa"


def test_default_super_admin_name_is_replaced_but_real_name_is_preserved():
    assert display_person_name("Super Admin", "super_admin") == "Administrator"
    assert display_person_name("Bayu Naufal", "super_admin") == "Bayu Naufal"


def test_platform_admin_is_displayed_as_main_administrator():
    assert display_role_name("platform_admin") == "Administrator Utama"


def test_platform_admin_default_name_uses_main_administrator_label():
    assert display_person_name("Super Admin", "platform_admin") == "Administrator Utama"
