String administratorDisplayName(String? fullName, {String? role}) {
  final normalized = (fullName ?? '').trim();
  if (normalized.isEmpty || normalized.toLowerCase() == 'super admin') {
    return role == 'platform_admin' ? 'Administrator Utama' : 'Administrator';
  }
  return normalized;
}

String administratorRoleLabel(String? role) {
  return switch (role) {
    'teacher' => 'GURU',
    'platform_admin' => 'ADMINISTRATOR UTAMA',
    _ => 'ADMINISTRATOR',
  };
}
