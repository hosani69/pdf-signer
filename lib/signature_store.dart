import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// A signature image saved on this device.
class SavedSignature {
  SavedSignature(this.file, this.bytes);
  final File file;
  final Uint8List bytes;
}

/// Keeps signature images as PNG files in the app's private folder,
/// so they can be reused every time the app is opened.
class SignatureStore {
  Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}signatures');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<List<SavedSignature>> list() async {
    final dir = await _dir();
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where(
              (f) =>
                  f.path.toLowerCase().endsWith('.png') ||
                  f.path.toLowerCase().endsWith('.jpg') ||
                  f.path.toLowerCase().endsWith('.jpeg'),
            )
            .toList()
          ..sort(
            (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
          );
    return [for (final f in files) SavedSignature(f, await f.readAsBytes())];
  }

  Future<SavedSignature> add(
    Uint8List bytes, {
    String extension = 'png',
  }) async {
    final dir = await _dir();
    final name = 'sig_${DateTime.now().millisecondsSinceEpoch}.$extension';
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(bytes, flush: true);
    return SavedSignature(file, bytes);
  }

  Future<void> delete(SavedSignature sig) async {
    if (await sig.file.exists()) await sig.file.delete();
  }
}
