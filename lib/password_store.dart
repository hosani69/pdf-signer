import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A password kept in the password manager.
class SavedPassword {
  SavedPassword({
    required this.key,
    required this.label,
    required this.password,
    required this.savedAt,
    this.lastUsed,
    this.manual = false,
  });

  /// Storage id: the SHA-256 of the PDF it was first saved for, or
  /// `m<timestamp>` for a password added by hand.
  final String key;

  /// File name it was saved for, or the name the user gave it.
  final String label;
  final String password;
  final DateTime savedAt;

  /// Last time it unlocked a file (used to try the likeliest ones first).
  final DateTime? lastUsed;

  /// Added by hand in the password manager rather than saved from a file.
  final bool manual;

  SavedPassword copyWith({
    String? label,
    String? password,
    DateTime? lastUsed,
  }) => SavedPassword(
    key: key,
    label: label ?? this.label,
    password: password ?? this.password,
    savedAt: savedAt,
    lastUsed: lastUsed ?? this.lastUsed,
    manual: manual,
  );

  Map<String, Object?> toJson() => {
    'name': label,
    'password': password,
    'saved': savedAt.toIso8601String(),
    if (lastUsed != null) 'used': lastUsed!.toIso8601String(),
    if (manual) 'manual': true,
  };
}

/// The password manager for protected PDFs.
///
/// Every saved password is tried, automatically, on every protected PDF
/// before the app asks for one: first the password saved for that exact
/// file, then the others, most recently used first.
///
/// Passwords are kept in the system's secure storage: on Android they are
/// encrypted with a key held in the Android Keystore, on Windows with the
/// user's Windows account (DPAPI).
class PasswordStore {
  PasswordStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _prefix = 'pdfpw_';

  /// The fingerprint that identifies [pdf]. Runs off the UI thread.
  static Future<String> fingerprint(Uint8List pdf) => compute(_sha256, pdf);

  static String _sha256(Uint8List bytes) => sha256.convert(bytes).toString();

  /// All saved passwords, most recently used (or saved) first.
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
        final password = m['password'] as String?;
        if (password == null) continue;
        out.add(
          SavedPassword(
            key: e.key.substring(_prefix.length),
            label: (m['name'] as String?) ?? 'Password',
            password: password,
            savedAt:
                DateTime.tryParse((m['saved'] as String?) ?? '') ??
                DateTime(2000),
            lastUsed: DateTime.tryParse((m['used'] as String?) ?? ''),
            manual: m['manual'] == true,
          ),
        );
      } catch (_) {}
    }
    DateTime recent(SavedPassword p) => p.lastUsed ?? p.savedAt;
    out.sort((a, b) => recent(b).compareTo(recent(a)));
    return out;
  }

  /// The passwords to try on the PDF with [fingerprint], in order, each
  /// distinct password once: the one saved for this file first, then the
  /// rest, most recently used first.
  Future<List<SavedPassword>> candidates(String fingerprint) async {
    final all = await list();
    final ordered = [
      ...all.where((p) => p.key == fingerprint),
      ...all.where((p) => p.key != fingerprint),
    ];
    final seen = <String>{};
    return [
      for (final p in ordered)
        if (seen.add(p.password)) p,
    ];
  }

  Future<String?> read(String fingerprint) async {
    try {
      final raw = await _storage.read(key: '$_prefix$fingerprint');
      if (raw == null) return null;
      return (jsonDecode(raw) as Map)['password'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(SavedPassword p) =>
      _storage.write(key: '$_prefix${p.key}', value: jsonEncode(p.toJson()));

  /// Saves the password typed for a file. If the same password is already
  /// saved, that entry is reused instead of adding a duplicate.
  Future<void> save(
    String fingerprint,
    String fileName,
    String password,
  ) async {
    for (final p in await list()) {
      if (p.password == password) {
        await markUsed(p);
        return;
      }
    }
    final now = DateTime.now();
    await _write(
      SavedPassword(
        key: fingerprint,
        label: fileName,
        password: password,
        savedAt: now,
        lastUsed: now,
      ),
    );
  }

  /// Adds a password by hand (for example one a bank uses for statements).
  /// Returns false if the same password is already saved.
  Future<bool> add(String label, String password) async {
    if ((await list()).any((p) => p.password == password)) return false;
    final now = DateTime.now();
    await _write(
      SavedPassword(
        key: 'm${now.microsecondsSinceEpoch}',
        label: label.trim().isEmpty ? 'Password' : label.trim(),
        password: password,
        savedAt: now,
        manual: true,
      ),
    );
    return true;
  }

  /// Changes the name or password of a saved entry.
  Future<void> update(SavedPassword p, {String? label, String? password}) =>
      _write(
        p.copyWith(
          label: (label == null || label.trim().isEmpty) ? null : label.trim(),
          password: password,
        ),
      );

  /// Records that [p] just unlocked a file, so it is tried first next time.
  Future<void> markUsed(SavedPassword p) =>
      _write(p.copyWith(lastUsed: DateTime.now()));

  Future<void> forget(String key) => _storage.delete(key: '$_prefix$key');

  Future<void> forgetAll() async {
    for (final p in await list()) {
      await forget(p.key);
    }
  }
}
