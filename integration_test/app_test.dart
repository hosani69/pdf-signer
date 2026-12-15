import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:pdf_signer/main.dart' as app;
import 'package:pdfrx/pdfrx.dart' show PdfViewer;
import 'package:signature/signature.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

final _tmp = Directory('/tmp/claude-0/e2e')..createSync(recursive: true);

base class _File extends PlatformFile {
  _File(this.f);
  final File f;
  @override
  String get name => f.uri.pathSegments.last;
  @override
  Uri get uri => f.uri;
  @override
  XFile get xFile => XFile(f.path);
  @override
  int? lengthSync() => f.lengthSync();
  @override
  Future<int?> length() async => f.lengthSync();
  @override
  Future<Uint8List> readAsBytes() => f.readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() => f.openRead().map(Uint8List.fromList);
}

class _FakePicker extends FilePickerPlatform {
  /// Files returned by the next pickFiles() calls, one list per call.
  final queue = <List<File>>[];
  Directory? folder;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [for (final f in queue.removeAt(0)) _File(f)];

  @override
  Future<Uri?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => folder?.uri;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final out = File('${_tmp.path}/$fileName')..writeAsBytesSync(bytes);
    return out.uri;
  }
}

Future<void> _snap(WidgetTester t, String name) async {
  await t.pumpAndSettle();
  File('${_tmp.path}/snap_request').writeAsStringSync(name);
  await t.runAsync(() => Future.delayed(const Duration(seconds: 2)));
}

Future<File> _makePdf(String name, {String? password, int pages = 2}) async {
  final src = sf.PdfDocument();
  for (var i = 1; i <= pages; i++) {
    final g = src.pages.add().graphics;
    g.drawString(
      'Service Agreement - page $i',
      sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 22),
      bounds: const Rect.fromLTWH(0, 0, 500, 40),
    );
    g.drawString(
      'Signature: ______________________',
      sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14),
      bounds: const Rect.fromLTWH(0, 600, 500, 30),
    );
  }
  if (password != null) {
    src.security.userPassword = password;
    src.security.ownerPassword = 'owner';
  }
  final f = File('${_tmp.path}/$name')..writeAsBytesSync(await src.save());
  src.dispose();
  return f;
}

/// Waits for real time to pass (PDF rendering, isolates, file IO).
Future<void> _wait(WidgetTester t, [int ms = 800]) async {
  await t.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
  await t.pump(const Duration(milliseconds: 400));
  await t.pumpAndSettle();
}

final _sigImage = find.byWidgetPredicate(
  (w) => w is Image && w.image is MemoryImage,
);

int _zoomPct(WidgetTester t) {
  final text = t
      .widgetList<Text>(find.textContaining('%'))
      .map((w) => w.data ?? '')
      .firstWhere((s) => RegExp(r'^\d+%$').hasMatch(s));
  return int.parse(text.substring(0, text.length - 1));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('open, zoom, sign, passwords, image conversions', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    final picker = _FakePicker();
    FilePickerPlatform.instance = picker;
    final pdf = await _makePdf('agreement.pdf');

    app.main();
    await t.pumpAndSettle();
    await _snap(t, '1_start');
    expect(find.text('Make a PDF from images'), findsOneWidget);

    // ---- Open and zoom
    picker.queue.add([pdf]);
    await t.tap(find.widgetWithText(FilledButton, 'Open PDF'));
    await _wait(t, 2000);
    expect(find.text('Page 1 of 2'), findsOneWidget);
    expect(_zoomPct(t), 100);
    await _snap(t, '2_opened');

    await t.tap(find.byTooltip('Zoom in'));
    await _wait(t);
    await t.tap(find.byTooltip('Zoom in'));
    await _wait(t);
    expect(_zoomPct(t), inInclusiveRange(150, 160));
    await _snap(t, '2b_zoomed');
    await t.tap(find.byTooltip('Zoom out'));
    await _wait(t);
    expect(_zoomPct(t), inInclusiveRange(120, 130));
    await t.tap(find.text('${_zoomPct(t)}%'));
    await _wait(t);
    expect(_zoomPct(t), 100);

    // Double-tap zooms in, double-tap again goes back to fit width.
    final viewer = t.getRect(find.byType(PdfViewer));
    final spot = Offset(viewer.center.dx, viewer.top + 200);
    await t.tapAt(spot);
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(spot);
    await _wait(t);
    expect(_zoomPct(t), inInclusiveRange(240, 260));
    await t.tapAt(spot);
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(spot);
    await _wait(t);
    expect(_zoomPct(t), 100);

    // Scroll down with a fling: the page indicator follows.
    await t.fling(find.byType(PdfViewer), const Offset(0, -2000), 3000);
    await _wait(t);
    expect(find.text('Page 2 of 2'), findsOneWidget);
    await _snap(t, '2c_scrolled');
    await t.tap(find.text('Page 2 of 2'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '1');
    await t.tap(find.widgetWithText(FilledButton, 'Go'));
    await _wait(t);
    expect(find.text('Page 1 of 2'), findsOneWidget);

    // ---- Sign
    await t.tap(find.text('Sign'));
    await t.pumpAndSettle();
    await t.tap(find.text('Draw new'));
    await t.pumpAndSettle();
    final pad = t.getRect(find.byType(Signature));
    final g = await t.startGesture(pad.center + const Offset(-200, 20));
    for (var i = 0; i <= 40; i++) {
      final x = -200 + i * 10.0;
      await g.moveTo(
        pad.center + Offset(x, 30 * ((i % 8) < 4 ? -1 : 1) * ((i % 4) / 4)),
      );
    }
    await g.up();
    await t.tap(find.text('Save'));
    await _wait(t, 500);

    await t.tapAt(spot);
    await _wait(t);
    expect(find.text('Delete'), findsOneWidget);
    expect(_sigImage, findsOneWidget);
    final w0 = t.getSize(_sigImage).width;
    await t.tap(find.text('Bigger'));
    await t.pumpAndSettle();
    expect(t.getSize(_sigImage).width, greaterThan(w0));
    final before = t.getTopLeft(_sigImage);
    await t.drag(_sigImage, const Offset(40, 60));
    await t.pumpAndSettle();
    expect(t.getTopLeft(_sigImage).dy - before.dy, greaterThan(30));
    await _snap(t, '3_signed');
    await t.tap(find.text('Done'));
    await _wait(t, 300);
    expect(find.text('Delete'), findsNothing);

    await t.tap(find.byTooltip('Save PDF'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await _wait(t, 1500);
    final signed = File('${_tmp.path}/agreement_signed.pdf');
    expect(signed.existsSync(), isTrue);

    // ---- PDF to images (signature included)
    final outDir = Directory('${_tmp.path}/pictures')..createSync();
    for (final f in outDir.listSync()) {
      f.deleteSync();
    }
    picker.folder = outDir;
    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    await _snap(t, '4_menu');
    await t.tap(find.text('PDF to images'));
    await t.pumpAndSettle();
    expect(
      find.textContaining('Signatures you placed are included'),
      findsOneWidget,
    );
    await _snap(t, '4b_pdf_to_images');
    await t.tap(find.text('PNG'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await _wait(t, 4000);
    final pics = outDir.listSync().map((f) => f.uri.pathSegments.last).toList()
      ..sort();
    expect(pics, ['agreement_signed_page1.png', 'agreement_signed_page2.png']);
    expect(find.textContaining('Saved 2 pictures'), findsOneWidget);

    // ---- Images to PDF (start a new file, discarding the placed signature)
    picker.queue.add([
      File('${outDir.path}/agreement_signed_page2.png'),
      File('${outDir.path}/agreement_signed_page1.png'),
    ]);
    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    await t.tap(find.text('Images to PDF'));
    await _wait(t, 500);
    expect(find.text('Page 1'), findsOneWidget);
    expect(find.text('Page 2'), findsOneWidget);
    await _snap(t, '5_images_to_pdf');
    await t.tap(find.text('Make PDF'));
    await _wait(t, 3000);
    expect(find.text('Open another PDF?'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Open'));
    await _wait(t, 2000);
    expect(find.textContaining('Images_'), findsWidgets);
    expect(find.text('Page 1 of 2'), findsOneWidget);
    await _snap(t, '5b_images_pdf_open');

    // ---- Password: ask, remember, then open without asking
    final locked = await _makePdf('locked.pdf', password: 'open-sesame');
    picker.queue.add([locked]);
    await t.tap(find.byTooltip('Open PDF'));
    await _wait(t, 1000);
    expect(find.text('Password needed'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'wrong');
    await t.tap(find.text('Unlock'));
    await _wait(t, 800);
    expect(find.text('Wrong password, try again.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'open-sesame');
    await _snap(t, '6_password');
    await t.tap(find.text('Unlock'));
    await _wait(t, 2000);
    expect(find.text('locked.pdf'), findsOneWidget);
    expect(find.textContaining('Password saved'), findsOneWidget);
    await _wait(t, 4500); // let the toast go

    picker.queue.add([locked]);
    await t.tap(find.byTooltip('Open PDF'));
    await _wait(t, 2000);
    expect(find.text('Password needed'), findsNothing);
    expect(
      find.text('Unlocked with saved password "locked.pdf".'),
      findsOneWidget,
    );
    await _snap(t, '6b_unlocked');

    // Sign and save the protected file: it needs the password internally.
    await t.tap(find.byTooltip('Save PDF'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await _wait(t, 1500);
    expect(find.textContaining('Saved PDF ('), findsOneWidget);

    // A different locked file with the same password opens without asking.
    final other = await _makePdf(
      'statement.pdf',
      password: 'open-sesame',
      pages: 1,
    );
    picker.queue.add([other]);
    await t.tap(find.byTooltip('Open PDF'));
    await _wait(t, 2000);
    expect(find.text('Password needed'), findsNothing);
    expect(find.text('statement.pdf'), findsOneWidget);

    // Password manager: add one by hand, then a file locked with it opens.
    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    await t.tap(find.text('Password manager'));
    await _wait(t, 500);
    expect(find.text('locked.pdf'), findsOneWidget);
    await t.tap(find.text('Add password'));
    await t.pumpAndSettle();
    await t.enterText(
      find.widgetWithText(TextField, 'Name (optional)'),
      'Bank statements',
    );
    await t.enterText(find.widgetWithText(TextField, 'Password'), 'bank-1234');
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await _wait(t, 500);
    expect(find.text('Bank statements'), findsOneWidget);
    await t.tap(find.byTooltip('Show password').first);
    await t.pumpAndSettle();
    await _snap(t, '7_password_manager');
    await t.tapAt(const Offset(5, 100));
    await t.pumpAndSettle();

    final bank = await _makePdf('bank.pdf', password: 'bank-1234', pages: 1);
    picker.queue.add([bank]);
    await t.tap(find.byTooltip('Open PDF'));
    await _wait(t, 2000);
    expect(find.text('Password needed'), findsNothing);
    expect(
      find.text('Unlocked with saved password "Bank statements".'),
      findsOneWidget,
    );

    // A file none of them opens: asks, saying the saved ones were tried.
    final unknown = await _makePdf('new.pdf', password: 'zzz', pages: 1);
    picker.queue.add([unknown]);
    await t.tap(find.byTooltip('Open PDF'));
    await _wait(t, 1000);
    expect(find.text('Password needed'), findsOneWidget);
    expect(
      find.text('None of your 2 saved passwords opened it.'),
      findsOneWidget,
    );
    await _snap(t, '7b_prompt_after_saved');
    await t.tap(find.text('Cancel'));
    await _wait(t, 800);
    expect(find.textContaining('This PDF is locked'), findsOneWidget);

    // Remove all: the locked file asks again.
    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    await t.tap(find.text('Password manager'));
    await _wait(t, 500);
    await t.tap(find.text('Remove all'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Remove all'));
    await _wait(t, 500);
    expect(find.textContaining('No saved passwords yet'), findsOneWidget);
    await t.tapAt(const Offset(5, 100));
    await t.pumpAndSettle();

    picker.queue.add([locked]);
    await t.tap(find.byTooltip('Open PDF'));
    await _wait(t, 1000);
    expect(find.text('Password needed'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await _wait(t, 800);
  });
}
