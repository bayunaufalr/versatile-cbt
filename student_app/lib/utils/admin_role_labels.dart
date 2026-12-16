String administratorDisplayName(String? fullName) {
  final normalized = (fullName ?? '').trim();
  if (normalized.isEmpty || normalized.toLowerCase() == 'super admin') {
    return 'Administrator';
  }
  return normalized;
}

String administratorRoleLabel(String? role) {
  return role == 'teacher' ? 'GURU' : 'ADMINISTRATOR';
}
