import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

// ---------------------------------------------------------------------------
// Image -> PDF
// ---------------------------------------------------------------------------

/// Page size for pictures turned into a PDF.
enum ImagePageSize {
  a4('A4 page', 'Each picture fits on an A4 page (portrait or landscape).'),
  fit('Same as picture', 'Each page is exactly the size of its picture.');

  const ImagePageSize(this.label, this.description);
  final String label;
  final String description;
}

/// A picture ready to put in a PDF: JPEG or PNG bytes, upright, with its size.
class _Prepared {
  _Prepared(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width, height;
}

/// Makes any supported picture (JPG, PNG, WEBP, BMP, GIF, TIFF...) usable in a
/// PDF: phone photos are turned upright using their EXIF orientation, and
/// formats the PDF library can't embed are converted to JPEG.
_Prepared _prepare(Uint8List bytes) {
  final format = img.findFormatForData(bytes);
  if (format == img.ImageFormat.jpg) {
    final orientation = img.decodeJpgExif(bytes)?.imageIfd.orientation ?? 1;
    if (orientation == 1) {
      final info = img.JpegDecoder().startDecode(bytes);
      if (info != null) return _Prepared(bytes, info.width, info.height);
    }
  } else if (format == img.ImageFormat.png) {
    final info = img.PngDecoder().startDecode(bytes);
    if (info != null) return _Prepared(bytes, info.width, info.height);
  }
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Unsupported picture');
  final upright = img.bakeOrientation(decoded);
  final out = upright.hasAlpha
      ? img.encodePng(upright)
      : img.encodeJpg(upright, quality: 90);
  return _Prepared(out, upright.width, upright.height);
}

/// Builds a PDF with one page per picture, in the given order.
/// [onProgress] is called with the number of pictures done.
Future<Uint8List> imagesToPdf(
  List<Uint8List> images,
  ImagePageSize pageSize, {
  void Function(int done)? onProgress,
}) async {
  final doc = sf.PdfDocument();
  try {
    for (var i = 0; i < images.length; i++) {
      final pic = await compute(_prepare, images[i]);
      final landscape = pic.width > pic.height;
      // A4 in PDF points (1/72 inch).
      const a4 = Size(595.28, 841.89);
      final Size page;
      final Rect box;
      if (pageSize == ImagePageSize.a4) {
        page = landscape ? Size(a4.height, a4.width) : a4;
        const margin = 24.0;
        final maxW = page.width - margin * 2, maxH = page.height - margin * 2;
        final scale = [
          maxW / pic.width,
          maxH / pic.height,
        ].reduce((a, b) => a < b ? a : b);
        final w = pic.width * scale, h = pic.height * scale;
        box = Rect.fromLTWH((page.width - w) / 2, (page.height - h) / 2, w, h);
      } else {
        // Treat pictures as 150 DPI so pages get a sensible physical size,
        // but keep within the PDF limit of 200 inches per side.
        var scale = 72 / 150;
        final longest =
            (pic.width > pic.height ? pic.width : pic.height) * scale;
        if (longest > 14400) scale *= 14400 / longest;
        page = Size(pic.width * scale, pic.height * scale);
        box = Rect.fromLTWH(0, 0, page.width, page.height);
      }
      final section = doc.sections!.add();
      section.pageSettings.size = page;
      // Without this, landscape sizes are turned to portrait.
      section.pageSettings.orientation = page.width > page.height
          ? sf.PdfPageOrientation.landscape
          : sf.PdfPageOrientation.portrait;
      section.pageSettings.margins.all = 0;
      section.pages.add().graphics.drawImage(sf.PdfBitmap(pic.bytes), box);
      onProgress?.call(i + 1);
    }
    doc.compressionLevel = sf.PdfCompressionLevel.best;
    return Uint8List.fromList(await doc.save());
  } finally {
    doc.dispose();
  }
}

// ---------------------------------------------------------------------------
// PDF -> images
// ---------------------------------------------------------------------------

enum ImageFormatChoice {
  jpg('JPG', 'Smaller files, best for sharing.', 'jpg', 'image/jpeg'),
  png('PNG', 'Lossless, sharpest text. Bigger files.', 'png', 'image/png');

  const ImageFormatChoice(this.label, this.description, this.ext, this.mime);
  final String label;
  final String description;
  final String ext;
  final String mime;
}

enum ImageQuality {
  normal('Normal (150 DPI)', 150),
  high('High (300 DPI)', 300);

  const ImageQuality(this.label, this.dpi);
  final String label;
  final int dpi;
}

/// One page rendered as a picture file.
class PageImage {
  PageImage(this.name, this.bytes, this.mime);
  final String name;
  final Uint8List bytes;
  final String mime;
}

class _RawPage {
  _RawPage(this.bgra, this.width, this.height, this.png);
  final Uint8List bgra;
  final int width, height;
  final bool png;
}

Uint8List _encode(_RawPage p) {
  final image = img.Image.fromBytes(
    width: p.width,
    height: p.height,
    bytes: p.bgra.buffer,
    bytesOffset: p.bgra.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.bgra,
  );
  return p.png
      ? img.encodePng(image, level: 6)
      : img.encodeJpg(image, quality: 90);
}

/// Renders each page of [pdf] as a picture and hands it to [onPage] as soon
/// as it is ready, so only one page is kept in memory at a time.
Future<void> pdfToImages(
  Uint8List pdf, {
  required String baseName,
  required ImageFormatChoice format,
  required ImageQuality quality,
  String? password,
  required Future<void> Function(PageImage image, int index, int total) onPage,
}) async {
  final doc = await rx.PdfDocument.openData(
    pdf,
    sourceName: 'convert',
    passwordProvider: password == null ? null : () => password,
  );
  try {
    final total = doc.pages.length;
    final digits = total.toString().length;
    for (var i = 0; i < total; i++) {
      final page = doc.pages[i];
      final scale = quality.dpi / 72.0;
      // Keep very large pages to a size a phone can handle (about 40 MP).
      var w = page.width * scale, h = page.height * scale;
      const maxPixels = 40e6;
      if (w * h > maxPixels) {
        final s = math.sqrt(maxPixels / (w * h));
        w *= s;
        h *= s;
      }
      final rendered = await page.render(
        fullWidth: w.roundToDouble(),
        fullHeight: h.roundToDouble(),
        backgroundColor: 0xffffffff,
      );
      if (rendered == null) continue;
      final bytes = await compute(
        _encode,
        _RawPage(
          rendered.pixels,
          rendered.width,
          rendered.height,
          format == ImageFormatChoice.png,
        ),
      );
      rendered.dispose();
      final n = (i + 1).toString().padLeft(digits, '0');
      await onPage(
        PageImage('${baseName}_page$n.${format.ext}', bytes, format.mime),
        i,
        total,
      );
    }
  } finally {
    await doc.dispose();
  }
}

/// Saves pictures where the user can find them.
/// Android: the Pictures/PDF Signer album (gallery). Windows: a folder the
/// user picked ([folder]).
class ImageSaver {
  static const _channel = MethodChannel('pdf_signer/system');

  /// Saves one picture. Returns where it went, for messages.
  static Future<String> save(PageImage image, {String? folder}) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod('saveImage', {
        'name': image.name,
        'mime': image.mime,
        'bytes': image.bytes,
      });
      return 'Pictures/PDF Signer';
    }
    final dir = folder ?? Directory.systemTemp.path;
    await File('$dir${Platform.pathSeparator}${image.name}')
        .writeAsBytes(image.bytes, flush: true);
    return dir;
  }
}
