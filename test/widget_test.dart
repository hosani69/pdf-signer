import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_signer/main.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

void main() {
  testWidgets('Start screen offers to open a PDF', (tester) async {
    await tester.pumpWidget(const PdfSignerApp());
    expect(find.text('Open a PDF to view and sign it.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Open PDF'), findsOneWidget);
  });

  test('Signature image is stamped into an existing PDF', () async {
    // A one-page PDF to sign.
    final src = sf.PdfDocument();
    src.pages.add().graphics.drawString('Contract', sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 20));
    final pdf = Uint8List.fromList(await src.save());
    src.dispose();

    // A tiny PNG "signature".
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawLine(const Offset(0, 5), const Offset(40, 5), ui.Paint()..strokeWidth = 3);
    final img = await rec.endRecording().toImage(40, 10);
    final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();

    final doc = sf.PdfDocument(inputBytes: pdf);
    final page = doc.pages[0];
    final size = page.getClientSize();
    page.graphics.drawImage(sf.PdfBitmap(png), Rect.fromLTWH(size.width * 0.5, size.height * 0.8, 120, 30));
    final out = Uint8List.fromList(await doc.save());
    doc.dispose();

    final reopened = sf.PdfDocument(inputBytes: out);
    expect(reopened.pages.count, 1);
    expect(String.fromCharCodes(out).contains('/Subtype /Image') || String.fromCharCodes(out).contains('/Subtype/Image'), isTrue);
    reopened.dispose();
  });
}
