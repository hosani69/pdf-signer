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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Each saved password must be tried on every new locked PDF before the
  // app asks for one, whatever file it was first saved for.
  testWidgets('saved passwords unlock new locked PDFs without asking', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final picker = _FakePicker();
    FilePickerPlatform.instance = picker;
    app.main();
    await t.pumpAndSettle();

    Future<void> open(File f) async {
      picker.queue.add([f]);
      final tip = find.byTooltip('Open PDF');
      await t.tap(
        tip.evaluate().isNotEmpty
            ? tip.first
            : find.widgetWithText(FilledButton, 'Open PDF'),
      );
      await _wait(t, 2000);
    }

    // Two passwords saved from two different files.
    for (final (name, pw) in [
      ('first.pdf', 'alpha-1'),
      ('second.pdf', 'beta-2'),
    ]) {
      await open(await _makePdf(name, password: pw, pages: 1));
      expect(find.text('Password needed'), findsOneWidget);
      await t.enterText(find.byType(TextField), pw);
      await t.tap(find.text('Unlock'));
      await _wait(t, 2000);
      expect(find.text(name), findsOneWidget);
      await _wait(t, 4500); // let the toast go
    }

    // New files locked with either password open without a prompt, even
    // when the right one is not the most recently used.
    for (final (name, pw, label) in [
      ('new-a.pdf', 'alpha-1', 'first.pdf'),
      ('new-b.pdf', 'beta-2', 'second.pdf'),
      ('new-a2.pdf', 'alpha-1', 'first.pdf'),
    ]) {
      await open(await _makePdf(name, password: pw, pages: 1));
      expect(find.text('Password needed'), findsNothing, reason: name);
      expect(find.text(name), findsOneWidget);
      expect(
        find.text('Unlocked with saved password "$label".'),
        findsOneWidget,
      );
      await _wait(t, 4500);
    }

    // Only when none of them works does it ask.
    await open(await _makePdf('other.pdf', password: 'gamma-3', pages: 1));
    expect(find.text('Password needed'), findsOneWidget);
    expect(
      find.text('None of your 2 saved passwords opened it.'),
      findsOneWidget,
    );
    await t.tap(find.text('Cancel'));
    await _wait(t, 800);
  });
}
