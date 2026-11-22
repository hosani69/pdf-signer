import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_signer/main.dart' as app;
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
  _FakePicker(this.pdf);
  final File pdf;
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
  }) async => [_File(pdf)];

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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('open, draw signature, place, save', (t) async {
    final src = sf.PdfDocument();
    for (var i = 1; i <= 2; i++) {
      final g = src.pages.add().graphics;
      g.drawString('Service Agreement - page $i', sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 22), bounds: const Rect.fromLTWH(0, 0, 500, 40));
      g.drawString('Signature: ______________________', sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14), bounds: const Rect.fromLTWH(0, 600, 500, 30));
    }
    final pdf = File('${_tmp.path}/agreement.pdf')..writeAsBytesSync(await src.save());
    src.dispose();
    FilePickerPlatform.instance = _FakePicker(pdf);

    app.main();
    await t.pumpAndSettle();
    await _snap(t, '1_start');

    await t.tap(find.widgetWithText(FilledButton, 'Open PDF'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(seconds: 2)));
    await _snap(t, '2_opened');

    await t.tap(find.text('Sign'));
    await t.pumpAndSettle();
    await t.tap(find.text('Draw new'));
    await t.pumpAndSettle();

    final pad = t.getRect(find.byType(Signature));
    final g = await t.startGesture(pad.center + const Offset(-200, 20));
    for (var i = 0; i <= 40; i++) {
      final x = -200 + i * 10.0;
      await g.moveTo(pad.center + Offset(x, 30 * ((i % 8) < 4 ? -1 : 1) * ((i % 4) / 4)));
    }
    await g.up();
    await _snap(t, '3_draw');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await t.pumpAndSettle();

    final page = t.getRect(find.byType(AspectRatio).first);
    await t.tapAt(Offset(page.left + page.width * 0.35, page.top + page.height * 0.4));
    await _snap(t, '4_placed');

    // A new signature is selected: big handles and the edit bar are visible.
    expect(find.text('Delete'), findsOneWidget);
    expect(find.byTooltip('Drag to resize'), findsOneWidget);
    final sig = find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage).first;
    double width() => t.getSize(sig).width;
    final w0 = width();

    // Bigger / Smaller buttons.
    await t.tap(find.text('Bigger'));
    await t.pumpAndSettle();
    expect(width(), greaterThan(w0));
    await t.tap(find.text('Smaller'));
    await t.tap(find.text('Smaller'));
    await t.pumpAndSettle();
    expect(width(), lessThan(w0 * 1.15));

    // Drag the corner handle with a finger.
    final w1 = width();
    await t.drag(find.byTooltip('Drag to resize'), const Offset(80, 30));
    await t.pumpAndSettle();
    expect(width(), greaterThan(w1 + 40));

    // Pinch with two fingers to make it smaller.
    final w2 = width();
    final c = t.getCenter(sig);
    final f1 = await t.startGesture(c - const Offset(100, 0), pointer: 7);
    final f2 = await t.startGesture(c + const Offset(100, 0), pointer: 8);
    for (var i = 1; i <= 20; i++) {
      await f1.moveTo(c - Offset(100 - i * 3.0, 0));
      await f2.moveTo(c + Offset(100 - i * 3.0, 0));
      await t.pump();
    }
    await f1.up();
    await f2.up();
    await t.pumpAndSettle();
    expect(width(), lessThan(w2 * 0.9));

    // One-finger drag moves it (vertically too) instead of scrolling the page.
    final before = t.getTopLeft(sig);
    await t.drag(sig, const Offset(40, 60));
    await t.pumpAndSettle();
    final after = t.getTopLeft(sig);
    expect(after.dy - before.dy, greaterThan(30));
    expect(after.dx - before.dx, greaterThan(15));
    await _snap(t, '4b_selected');

    // Done hides the controls; tapping the signature brings them back.
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);
    await t.tap(sig);
    await t.pumpAndSettle();
    expect(find.text('Delete'), findsOneWidget);

    // Delete with the red corner button, then place it again.
    await t.tap(find.byTooltip('Delete signature'));
    await t.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage), findsNothing);
    await t.tap(find.text('Sign'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await t.pumpAndSettle();
    await t.tap(find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage).first);
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await t.tapAt(Offset(page.left + page.width * 0.35, page.top + page.height * 0.4));
    await t.pumpAndSettle();
    expect(find.text('Delete'), findsOneWidget);

    await t.tap(find.byTooltip('Save PDF'));
    await t.pumpAndSettle();
    expect(find.text('Smallest file'), findsOneWidget);
    await _snap(t, '4c_compression');
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(seconds: 1)));
    await t.pumpAndSettle();
    expect(File('${_tmp.path}/agreement_signed.pdf').existsSync(), isTrue);
    File('${_tmp.path}/agreement_signed.pdf').renameSync('${_tmp.path}/out_standard.pdf');

    // Save again with "Smallest file": pages become images.
    await t.tap(find.byTooltip('Save PDF'));
    await t.pumpAndSettle();
    await t.tap(find.text('Smallest file'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(seconds: 3)));
    await t.pumpAndSettle();
    final smallest = File('${_tmp.path}/agreement_signed.pdf');
    expect(smallest.existsSync(), isTrue);
    final reopened = sf.PdfDocument(inputBytes: smallest.readAsBytesSync());
    expect(reopened.pages.count, 2);
    reopened.dispose();
    expect(find.textContaining('Saved PDF ('), findsOneWidget);
    await _snap(t, '4d_saved_toast');

    // Menu offers "Set as default PDF viewer".
    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    expect(find.text('Set as default PDF viewer'), findsOneWidget);
    await t.tapAt(const Offset(5, 300));
    await t.pumpAndSettle();

    // Saved signature is listed for reuse.
    await t.tap(find.text('Sign'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await _snap(t, '5_saved_list');
  });
}
