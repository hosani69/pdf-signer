import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

/// A signature placed on a page. Position and width are fractions of the
/// page size (0..1) so they map exactly to the PDF when saving.
class Placement {
  Placement({
    required this.page,
    required this.png,
    required this.aspect,
    required this.x,
    required this.y,
    required this.w,
  });
  final int page; // 0-based
  final Uint8List png;
  final double aspect; // image height / width
  double x, y, w;
}

/// How much to shrink the PDF when saving or sharing.
enum Compression {
  none(
    'Original quality',
    'No compression. Text stays selectable.',
    null,
    null,
  ),
  standard(
    'Compressed',
    'Lossless clean-up. Same quality, a bit smaller for text documents.',
    null,
    null,
  ),
  small(
    'Small file',
    'Pages saved as images (150 DPI). Good for email and chat.',
    150,
    70,
  ),
  smallest(
    'Smallest file',
    'Pages saved as images (100 DPI). Lowest quality, smallest size.',
    100,
    50,
  );

  const Compression(this.label, this.description, this.dpi, this.jpegQuality);
  final String label;
  final String description;
  final int? dpi;
  final int? jpegQuality;
}

/// Writes every signature into [original] and applies [compression].
Future<Uint8List> exportPdf(
  Uint8List original,
  List<Placement> placements,
  Compression compression, {
  String? password,
}) async {
  // A protected PDF needs its password to be edited; the saved file keeps
  // the same protection (except image-only files, which are new PDFs).
  final doc = sf.PdfDocument(inputBytes: original, password: password);
  for (final p in placements) {
    final page = doc.pages[p.page];
    final size = page.getClientSize();
    final w = p.w * size.width;
    // Keep the image's own aspect ratio in PDF points.
    final h = w * p.aspect;
    page.graphics.drawImage(
      sf.PdfBitmap(p.png),
      Rect.fromLTWH(p.x * size.width, p.y * size.height, w, h),
    );
  }
  if (compression != Compression.none) {
    doc.compressionLevel = sf.PdfCompressionLevel.best;
    doc.fileStructure.incrementalUpdate = false;
  }
  final signed = Uint8List.fromList(await doc.save());
  doc.dispose();

  if (compression.dpi == null) {
    // Lossless compression can occasionally come out larger; never make it worse.
    return compression == Compression.standard &&
            signed.length > original.length &&
            placements.isEmpty
        ? original
        : signed;
  }
  return _rasterize(
    signed,
    compression.dpi!,
    compression.jpegQuality!,
    password,
  );
}

/// Re-creates the PDF with each page as a JPEG image.
Future<Uint8List> _rasterize(
  Uint8List pdf,
  int dpi,
  int quality,
  String? password,
) async {
  final src = await rx.PdfDocument.openData(
    pdf,
    sourceName: 'export',
    passwordProvider: password == null ? null : () => password,
  );
  final out = sf.PdfDocument();
  try {
    for (final page in src.pages) {
      final scale = dpi / 72.0;
      final pw = (page.width * scale).round();
      final ph = (page.height * scale).round();
      final rendered = await page.render(
        fullWidth: pw.toDouble(),
        fullHeight: ph.toDouble(),
        backgroundColor: 0xffffffff,
      );
      if (rendered == null) continue;
      final jpg = await compute(
        _encodeJpeg,
        _RawPage(rendered.pixels, rendered.width, rendered.height, quality),
      );
      rendered.dispose();

      final section = out.sections!.add();
      section.pageSettings.size = Size(page.width, page.height);
      // Without this, landscape sizes are turned to portrait.
      section.pageSettings.orientation = page.width > page.height
          ? sf.PdfPageOrientation.landscape
          : sf.PdfPageOrientation.portrait;
      section.pageSettings.margins.all = 0;
      final newPage = section.pages.add();
      newPage.graphics.drawImage(
        sf.PdfBitmap(jpg),
        Rect.fromLTWH(0, 0, page.width, page.height),
      );
    }
    out.compressionLevel = sf.PdfCompressionLevel.best;
    return Uint8List.fromList(await out.save());
  } finally {
    out.dispose();
    await src.dispose();
  }
}

class _RawPage {
  _RawPage(this.bgra, this.width, this.height, this.quality);
  final Uint8List bgra;
  final int width, height, quality;
}

Uint8List _encodeJpeg(_RawPage p) {
  final image = img.Image.fromBytes(
    width: p.width,
    height: p.height,
    bytes: p.bgra.buffer,
    bytesOffset: p.bgra.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.bgra,
  );
  return img.encodeJpg(image, quality: p.quality);
}

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}
