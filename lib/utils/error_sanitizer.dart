import 'package:cloud_firestore/cloud_firestore.dart';

/// Menyaring pesan error agar nama layanan/database internal (Firestore/Firebase)
/// tidak pernah bocor ke notifikasi UI pengguna.
String sanitizeErrorMessage(
  Object? error, {
  String fallback = 'Terjadi kendala saat memproses permintaan.',
}) {
  if (error == null) return fallback;

  if (error is FirebaseException) {
    switch (error.code) {
      case 'permission-denied':
        return 'Akses ditolak. Anda tidak memiliki izin untuk aksi ini.';
      case 'unauthenticated':
        return 'Sesi berakhir. Silakan login ulang.';
      case 'unavailable':
        return 'Koneksi ke server sedang terganggu. Coba lagi beberapa saat.';
      case 'not-found':
        return 'Data tidak ditemukan.';
      default:
        return fallback;
    }
  }

  final raw = error.toString();
  final lower = raw.toLowerCase();
  if (lower.contains('permission-denied') ||
      lower.contains('permission_denied') ||
      lower.contains('missing or insufficient permissions')) {
    return 'Akses ditolak. Anda tidak memiliki izin untuk aksi ini.';
  }
  if (lower.contains('firebase') ||
      lower.contains('firestore') ||
      lower.contains('cloud_firestore')) {
    return fallback;
  }
  return raw;
}
