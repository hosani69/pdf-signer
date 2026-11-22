import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_signer/pdf_export.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

/// A "scanned" PDF: one big high-quality photo per page, like a phone scan.
Future<Uint8List> _scannedPdf() async {
  final photo = img.Image(width: 1600, height: 2200);
  for (final px in photo) {
    final n = (px.x * 7919 + px.y * 104729) % 97;
    px
      ..r = (px.x * 255 ~/ 1600 + n) % 256
      ..g = (px.y * 255 ~/ 2200 + n * 2) % 256
      ..b = (n * 3) % 256;
  }
  final jpg = img.encodeJpg(photo, quality: 95);
  final doc = sf.PdfDocument();
  for (var i = 0; i < 2; i++) {
    final p = doc.pages.add();
    final s = p.getClientSize();
    p.graphics.drawImage(sf.PdfBitmap(jpg), Rect.fromLTWH(0, 0, s.width, s.height));
  }
  final out = Uint8List.fromList(await doc.save());
  doc.dispose();
  return out;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('each compression level gives a valid, smaller PDF', (t) async {
    await t.runAsync(() async {
      await pdfrxFlutterInitialize();
      final src = await _scannedPdf();
      final sizes = <Compression, int>{};
      for (final c in Compression.values) {
        final out = await exportPdf(src, const [], c);
        final d = sf.PdfDocument(inputBytes: out);
        expect(d.pages.count, 2, reason: c.name);
        d.dispose();
        sizes[c] = out.length;
        File('/tmp/claude-0/e2e/compress_${c.name}.pdf').writeAsBytesSync(out);
      }
      // ignore: avoid_print
      print('SIZES original=${src.length} ${sizes.map((k, v) => MapEntry(k.name, v))}');
      expect(sizes[Compression.small]!, lessThan(sizes[Compression.none]!));
      expect(sizes[Compression.smallest]!, lessThan(sizes[Compression.small]!));
    });
  });
}
