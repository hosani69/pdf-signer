import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf_signer/convert.dart';
import 'package:pdf_signer/password_store.dart';
import 'package:pdf_signer/pdf_export.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

Future<Uint8List> _pdf({String? userPassword, int pages = 2}) async {
  final doc = sf.PdfDocument();
  for (var i = 0; i < pages; i++) {
    doc.pages.add().graphics.drawString(
      'Page ${i + 1}',
      sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 20),
    );
  }
  if (userPassword != null) {
    doc.security.userPassword = userPassword;
    doc.security.ownerPassword = 'owner-$userPassword';
  }
  final out = Uint8List.fromList(await doc.save());
  doc.dispose();
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Saved passwords', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    test('save, read, list and forget', () async {
      final store = PasswordStore();
      final a = await PasswordStore.fingerprint(Uint8List.fromList([1, 2, 3]));
      final b = await PasswordStore.fingerprint(Uint8List.fromList([4, 5, 6]));
      expect(a, isNot(b));
      expect(await store.read(a), isNull);

      await store.save(a, 'contract.pdf', 's3cret');
      await store.save(b, 'bank.pdf', 'pässwörd "quoted"');
      expect(await store.read(a), 's3cret');
      expect(await store.read(b), 'pässwörd "quoted"');
      expect((await store.list()).map((p) => p.label).toSet(), {
        'contract.pdf',
        'bank.pdf',
      });

      await store.forget(a);
      expect(await store.read(a), isNull);
      expect(await store.list(), hasLength(1));

      await store.forgetAll();
      expect(await store.list(), isEmpty);
    });

    test('every saved password is a candidate, this file first', () async {
      final store = PasswordStore();
      await store.save('file1', 'one.pdf', 'aaa');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await store.save('file2', 'two.pdf', 'bbb');
      expect(await store.add('Bank', 'ccc'), isTrue);
      // Same password again: no duplicate.
      expect(await store.add('Bank again', 'ccc'), isFalse);
      await store.save('file3', 'three.pdf', 'aaa');
      expect(await store.list(), hasLength(3));

      // Unknown file: all three, most recently used first ('aaa' was just
      // used again by saving it for file3).
      final forNew = await store.candidates('unknown');
      expect(forNew.map((p) => p.password), ['aaa', 'ccc', 'bbb']);

      // The password saved for this exact file comes first.
      final forTwo = await store.candidates('file2');
      expect(forTwo.first.password, 'bbb');
      expect(forTwo, hasLength(3));

      // Using one moves it to the front for other files.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await store.markUsed(forTwo.first);
      expect((await store.candidates('unknown')).first.password, 'bbb');

      // Rename and change a manual entry.
      final bank = (await store.list()).firstWhere((p) => p.manual);
      await store.update(bank, label: 'Bank statements', password: 'ddd');
      final edited = (await store.list()).firstWhere((p) => p.manual);
      expect(edited.label, 'Bank statements');
      expect(edited.password, 'ddd');
    });

    test('same file contents give the same fingerprint', () async {
      final pdf = await _pdf();
      expect(
        await PasswordStore.fingerprint(pdf),
        await PasswordStore.fingerprint(Uint8List.fromList(pdf)),
      );
    });
  });

  test('a protected PDF can be signed with its password', () async {
    final locked = await _pdf(userPassword: 'abc');
    expect(() => sf.PdfDocument(inputBytes: locked), throwsA(anything));
    final png = img.encodePng(img.Image(width: 40, height: 10));
    final out = await exportPdf(
      locked,
      [Placement(page: 0, png: png, aspect: 0.25, x: 0.5, y: 0.8, w: 0.3)],
      Compression.standard,
      password: 'abc',
    );
    // Still protected, still opens with the same password.
    expect(() => sf.PdfDocument(inputBytes: out), throwsA(anything));
    final reopened = sf.PdfDocument(inputBytes: out, password: 'abc');
    expect(reopened.pages.count, 2);
    reopened.dispose();
  });

  test('images to PDF: one page per picture, photos turned upright', () async {
    final wide = img.encodePng(img.Image(width: 300, height: 100));
    // A 100x300 JPEG whose EXIF says "rotate 90°": it should end up 300x100.
    final rotated = img.Image(width: 100, height: 300)
      ..exif.imageIfd.orientation = 6;
    final jpg = img.encodeJpg(rotated);
    final webp = img.encodeBmp(img.Image(width: 50, height: 80));

    var progress = 0;
    final pdf = await imagesToPdf(
      [wide, jpg, webp],
      ImagePageSize.fit,
      onProgress: (n) => progress = n,
    );
    expect(progress, 3);
    final doc = sf.PdfDocument(inputBytes: pdf);
    expect(doc.pages.count, 3);
    final s0 = doc.pages[0].size, s1 = doc.pages[1].size;
    expect(s0.width, greaterThan(s0.height));
    expect(s1.width, greaterThan(s1.height), reason: 'EXIF rotation applied');
    doc.dispose();

    final a4 = sf.PdfDocument(
      inputBytes: await imagesToPdf([wide], ImagePageSize.a4),
    );
    expect(a4.pages[0].size.width.round(), 842); // landscape A4
    a4.dispose();
  });

  test('PDF to images renders every page (protected PDF too)', () async {
    await rx.pdfrxInitialize();
    final locked = await _pdf(userPassword: 'pw', pages: 3);
    final got = <PageImage>[];
    await pdfToImages(
      locked,
      baseName: 'doc',
      format: ImageFormatChoice.png,
      quality: ImageQuality.normal,
      password: 'pw',
      onPage: (image, i, total) async {
        expect(total, 3);
        got.add(image);
      },
    );
    expect(got.map((g) => g.name), [
      'doc_page1.png',
      'doc_page2.png',
      'doc_page3.png',
    ]);
    final first = img.decodePng(got.first.bytes)!;
    // A4 at 150 DPI is about 1240 x 1754 pixels.
    expect(first.width, closeTo(1240, 3));
    expect(first.height, closeTo(1754, 3));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('small-file compression keeps landscape pages landscape', () async {
    await rx.pdfrxInitialize();
    final src = sf.PdfDocument();
    src.pageSettings.orientation = sf.PdfPageOrientation.landscape;
    src.pages.add();
    final pdf = Uint8List.fromList(await src.save());
    src.dispose();
    final out = sf.PdfDocument(
      inputBytes: await exportPdf(pdf, [], Compression.small),
    );
    final size = out.pages[0].size;
    expect(size.width, greaterThan(size.height));
    out.dispose();
  });
}
