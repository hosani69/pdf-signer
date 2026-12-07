import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A password remembered for one PDF file.
class SavedPassword {
  SavedPassword(this.key, this.fileName, this.password, this.savedAt);
  final String key;
  final String fileName;
  final String password;
  final DateTime savedAt;
}

/// Remembers passwords of protected PDFs so they open without asking again.
///
/// Passwords are kept in the system's secure storage: on Android they are
/// encrypted with a key held in the Android Keystore, on Windows they are
/// encrypted with the user's Windows account (DPAPI). Each password is tied
/// to the file's contents (a SHA-256 fingerprint), so it still works after
/// the file is renamed or opened from another app, and is never tried on a
/// different file.
class PasswordStore {
  PasswordStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _prefix = 'pdfpw_';

  /// The fingerprint that identifies [pdf]. Runs off the UI thread.
  static Future<String> fingerprint(Uint8List pdf) => compute(_sha256, pdf);

  static String _sha256(Uint8List bytes) => sha256.convert(bytes).toString();

  Future<String?> read(String fingerprint) async {
    try {
      final raw = await _storage.read(key: '$_prefix$fingerprint');
      if (raw == null) return null;
      return (jsonDecode(raw) as Map)['password'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String fingerprint, String fileName, String password) =>
      _storage.write(
        key: '$_prefix$fingerprint',
        value: jsonEncode({
          'name': fileName,
          'password': password,
          'saved': DateTime.now().toIso8601String(),
        }),
      );

  Future<void> forget(String fingerprint) =>
      _storage.delete(key: '$_prefix$fingerprint');

  Future<List<SavedPassword>> list() async {
    final Map<String, String> all;
    try {
      all = await _storage.readAll();
    } catch (_) {
      return [];
    }
    final out = <SavedPassword>[];
    for (final e in all.entries) {
      if (!e.key.startsWith(_prefix)) continue;
      try {
        final m = jsonDecode(e.value) as Map;
        out.add(
          SavedPassword(
            e.key.substring(_prefix.length),
            (m['name'] as String?) ?? 'document.pdf',
            (m['password'] as String?) ?? '',
            DateTime.tryParse((m['saved'] as String?) ?? '') ?? DateTime(2000),
          ),
        );
      } catch (_) {}
    }
    out.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return out;
  }

  Future<void> forgetAll() async {
    for (final p in await list()) {
      await forget(p.key);
    }
  }
}
