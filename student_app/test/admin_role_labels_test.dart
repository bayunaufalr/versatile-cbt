import 'package:flutter_test/flutter_test.dart';
import 'package:versatile_cbt/utils/admin_role_labels.dart';

void main() {
  test('nama default Super Admin ditampilkan sebagai Administrator', () {
    expect(administratorDisplayName('Super Admin'), 'Administrator');
    expect(administratorDisplayName(null), 'Administrator');
  });

  test('nama default Administrator Utama ditampilkan sesuai peran', () {
    expect(
      administratorDisplayName('Super Admin', role: 'platform_admin'),
      'Administrator Utama',
    );
  });

  test('nama asli administrator tetap ditampilkan', () {
    expect(administratorDisplayName('Bayu Naufal'), 'Bayu Naufal');
  });

  test('label role tidak mengubah role internal', () {
    expect(administratorRoleLabel('super_admin'), 'ADMINISTRATOR');
    expect(administratorRoleLabel('admin'), 'ADMINISTRATOR');
    expect(administratorRoleLabel('teacher'), 'GURU');
    expect(administratorRoleLabel('platform_admin'), 'ADMINISTRATOR UTAMA');
  });
}
