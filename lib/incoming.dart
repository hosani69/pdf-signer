import 'dart:io';

import 'package:flutter/services.dart';

/// A PDF handed to the app by the system ("Open with", Share, or a
/// double-click on Windows).
class IncomingPdf {
  IncomingPdf(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// Bridges the app to the operating system: PDFs opened from other apps,
/// and the "default PDF viewer" settings.
class SystemIntegration {
  SystemIntegration._();
  static final instance = SystemIntegration._();

  static const _channel = MethodChannel('pdf_signer/system');

  /// Called when another app sends a PDF while this app is already open.
  void Function(IncomingPdf pdf)? onPdf;

  /// File path passed on the Windows command line (double-click / Open with).
  String? windowsLaunchPath;

  void init() {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onPdf') {
          final pdf = _decode(call.arguments);
          if (pdf != null) onPdf?.call(pdf);
        }
      });
    }
  }

  /// The PDF the app was started with, if any.
  Future<IncomingPdf?> initialPdf() async {
    if (Platform.isAndroid) {
      return _decode(await _channel.invokeMethod('getInitialPdf'));
    }
    final path = windowsLaunchPath;
    if (path != null &&
        path.toLowerCase().endsWith('.pdf') &&
        File(path).existsSync()) {
      return IncomingPdf(
        path.split(RegExp(r'[\\/]')).last,
        await File(path).readAsBytes(),
      );
    }
    return null;
  }

  IncomingPdf? _decode(dynamic args) {
    if (args is! Map) return null;
    final bytes = args['bytes'];
    if (bytes is! Uint8List) return null;
    return IncomingPdf((args['name'] as String?) ?? 'document.pdf', bytes);
  }

  /// Lets the user make this app the default PDF viewer.
  /// Android: opens the system "Default apps" screen.
  /// Windows: registers the app for .pdf files, then opens the Default apps page.
  Future<void> openDefaultAppSettings() async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod('openDefaultAppsSettings');
    } else if (Platform.isWindows) {
      await _registerWindows();
      final r = await Process.run('cmd', [
        '/c',
        'start',
        '',
        'ms-settings:defaultapps?registeredAppUser=PDF%20Signer',
      ]);
      if (r.exitCode != 0) {
        await Process.run('cmd', [
          '/c',
          'start',
          '',
          'ms-settings:defaultapps',
        ]);
      }
    }
  }

  Future<void> _registerWindows() async {
    final exe = Platform.resolvedExecutable;
    const progId = 'PdfSigner.pdf';
    Future<void> reg(
      String key,
      String? name,
      String value, {
      String type = 'REG_SZ',
    }) async {
      await Process.run('reg', [
        'add',
        'HKCU\\$key',
        if (name == null) '/ve' else ...['/v', name],
        '/t',
        type,
        if (type != 'REG_NONE') ...['/d', value],
        '/f',
      ]);
    }

    await reg('Software\\Classes\\$progId', null, 'PDF Document');
    await reg('Software\\Classes\\$progId\\DefaultIcon', null, '"$exe",0');
    await reg(
      'Software\\Classes\\$progId\\shell\\open\\command',
      null,
      '"$exe" "%1"',
    );
    await reg(
      'Software\\Classes\\.pdf\\OpenWithProgids',
      progId,
      '',
      type: 'REG_NONE',
    );
    await reg(
      'Software\\PdfSigner\\Capabilities',
      'ApplicationName',
      'PDF Signer',
    );
    await reg(
      'Software\\PdfSigner\\Capabilities',
      'ApplicationDescription',
      'View and sign PDF files',
    );
    await reg(
      'Software\\PdfSigner\\Capabilities\\FileAssociations',
      '.pdf',
      progId,
    );
    await reg(
      'Software\\RegisteredApplications',
      'PDF Signer',
      'Software\\PdfSigner\\Capabilities',
    );
  }
}
