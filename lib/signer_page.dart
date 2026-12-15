import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'convert.dart';
import 'draw_signature_dialog.dart';
import 'incoming.dart';
import 'password_store.dart';
import 'pdf_export.dart';
import 'sheets.dart';
import 'signature_store.dart';

class SignerPage extends StatefulWidget {
  const SignerPage({super.key});

  @override
  State<SignerPage> createState() => _SignerPageState();
}

class _SignerPageState extends State<SignerPage> {
  final _store = SignatureStore();
  final _passwords = PasswordStore();
  PdfDocument? _doc;
  PdfDocumentRef? _docRef;
  String? _password; // password of the open PDF, if it is protected
  Uint8List? _pdfBytes;
  String _fileName = '';
  final List<Placement> _placements = [];
  Uint8List? _pending; // signature waiting to be placed with a tap
  double _pendingAspect = 0.4;
  bool _busy = false;
  double? _progress; // 0..1 while converting, shown in the top bar
  Placement? _selected; // signature currently being edited
  double _pinchStartW = 0;
  final _viewer = PdfViewerController();

  @override
  void initState() {
    super.initState();
    final system = SystemIntegration.instance;
    // A PDF sent from another app while this one is open.
    system.onPdf = (pdf) => _loadPdf(pdf.bytes, pdf.name);
    // A PDF the app was opened with.
    system
        .initialPdf()
        .then((pdf) {
          if (pdf != null && mounted) _loadPdf(pdf.bytes, pdf.name);
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    SystemIntegration.instance.onPdf = null;
    _doc?.dispose();
    super.dispose();
  }

  void _toast(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _openPdf() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (files.isEmpty) return;
    final bytes = await files.first.readAsBytes();
    await _loadPdf(bytes, files.first.name);
  }

  Future<void> _loadPdf(Uint8List bytes, String name) async {
    if (_placements.isNotEmpty && _doc != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Open another PDF?'),
          content: Text(
            'Signatures you placed on $_fileName have not been saved.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep working'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Open'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      final fingerprint = await PasswordStore.fingerprint(bytes);
      // Every saved password is tried before asking: the one saved for this
      // file first, then the others, most recently used first.
      final candidates = await _passwords.candidates(fingerprint);
      var next = 0;
      SavedPassword? usedEntry; // saved password being tried
      String? tried; // last password given to the PDF
      var asked = false, remember = false;
      final doc = await PdfDocument.openData(
        Uint8List.fromList(bytes),
        // Unique per load, so the viewer never mixes up two files.
        sourceName: '$name#${DateTime.now().microsecondsSinceEpoch}',
        // Called only for protected PDFs: saved passwords first, then ask.
        passwordProvider: () async {
          if (next < candidates.length) {
            usedEntry = candidates[next++];
            return tried = usedEntry!.password;
          }
          usedEntry = null;
          if (mounted) setState(() => _busy = false);
          final answer = await _askPassword(
            name,
            wrong: asked,
            savedTried: candidates.length,
          );
          if (answer == null) return null;
          if (mounted) setState(() => _busy = true);
          asked = true;
          remember = answer.remember;
          return tried = answer.password;
        },
      );
      String? note;
      final entry = usedEntry;
      if (asked) {
        if (remember) {
          await _passwords.save(fingerprint, name, tried!);
          note = 'Password saved. It will be tried on every locked PDF from now on.';
        }
      } else if (entry != null) {
        await _passwords.markUsed(entry);
        note = 'Unlocked with saved password "${entry.label}".';
      }
      final old = _doc;
      setState(() {
        _doc = doc;
        _docRef = PdfDocumentRefDirect(doc, autoDispose: false);
        _password = tried;
        _pdfBytes = bytes;
        _fileName = name;
        _placements.clear();
        _pending = null;
        _selected = null;
      });
      // Dispose the previous file once the viewer has let go of it.
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      if (note != null) _toast(note);
    } on PdfPasswordException {
      _toast('This PDF is locked. Enter its password to open it.');
    } catch (e) {
      _toast('Could not open this PDF: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Asks for the password of a protected PDF.
  Future<({String password, bool remember})?> _askPassword(
    String name, {
    required bool wrong,
    required int savedTried,
  }) {
    final text = TextEditingController();
    var remember = true;
    var hidden = true;
    return showDialog<({String password, bool remember})>(
      context: context,
      barrierDismissible: false,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) {
          void submit() =>
              Navigator.pop(c, (password: text.text, remember: remember));
          return AlertDialog(
            icon: const Icon(Icons.lock_outline),
            title: const Text('Password needed'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('"$name" is protected. Enter its password to open it.'),
                if (savedTried > 0 && !wrong) ...[
                  const SizedBox(height: 8),
                  Text(
                    savedTried == 1
                        ? 'Your saved password did not open it.'
                        : 'None of your $savedTried saved passwords opened it.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                TextField(
                  controller: text,
                  autofocus: true,
                  obscureText: hidden,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    border: const OutlineInputBorder(),
                    errorText: wrong ? 'Wrong password, try again.' : null,
                    suffixIcon: IconButton(
                      tooltip: hidden ? 'Show password' : 'Hide password',
                      icon: Icon(
                        hidden ? Icons.visibility : Icons.visibility_off,
                      ),
                      onPressed: () => setDialog(() => hidden = !hidden),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  value: remember,
                  onChanged: (v) => setDialog(() => remember = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Remember password on this device'),
                  subtitle: const Text(
                    'Stored encrypted and tried on every locked PDF. Manage it in Password manager.',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Cancel'),
              ),
              FilledButton(onPressed: submit, child: const Text('Unlock')),
            ],
          );
        },
      ),
    );
  }

  Future<void> _chooseSignature() async {
    final png = await showModalBottomSheet<Uint8List>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SignaturePicker(store: _store),
    );
    if (png == null) return;
    final codec = await ui.instantiateImageCodec(png);
    final img = (await codec.getNextFrame()).image;
    setState(() {
      _pending = png;
      _pendingAspect = img.height / img.width;
    });
    img.dispose();
    _toast('Tap on a page where the signature should go.');
  }

  /// Places the pending signature centred on ([fx], [fy]), given as fractions
  /// of the page size.
  void _placeAt(int pageIndex, double fx, double fy, Size pageSize) {
    final png = _pending;
    if (png == null) return;
    const w = 0.3;
    final h = w * _pendingAspect * pageSize.width / pageSize.height;
    setState(() {
      _placements.add(
        _selected = Placement(
          page: pageIndex,
          png: png,
          aspect: _pendingAspect,
          x: (fx - w / 2).clamp(0.0, 1.0 - w),
          y: (fy - h / 2).clamp(0.0, (1.0 - h).clamp(0.0, 1.0)),
          w: w,
        ),
      );
      _pending = null;
    });
  }

  String get _outName {
    final base = _fileName.toLowerCase().endsWith('.pdf')
        ? _fileName.substring(0, _fileName.length - 4)
        : _fileName;
    return _placements.isEmpty ? '$base.pdf' : '${base}_signed.pdf';
  }

  /// Saves (or shares) the PDF with signatures, after asking how much to compress it.
  Future<void> _export({required bool share}) async {
    final bytes = _pdfBytes;
    if (bytes == null) return;
    setState(() => _selected = null);
    final compression = await showModalBottomSheet<Compression>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) =>
          CompressionSheet(share: share, originalSize: bytes.length),
    );
    if (compression == null) return;
    setState(() => _busy = true);
    try {
      final out = await exportPdf(
        bytes,
        _placements,
        compression,
        password: _password,
      );
      final sizeNote =
          '${formatSize(out.length)}, original ${formatSize(bytes.length)}';
      if (share) {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}${Platform.pathSeparator}$_outName');
        await file.writeAsBytes(out, flush: true);
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile(file.path, mimeType: 'application/pdf', name: _outName),
            ],
            subject: _outName,
          ),
        );
      } else {
        final uri = await FilePicker.saveFile(
          dialogTitle: 'Save PDF',
          fileName: _outName,
          bytes: out,
          mimeType: 'application/pdf',
        );
        if (uri != null) _toast('Saved PDF ($sizeNote).');
      }
    } catch (e) {
      _toast(share ? 'Could not share: $e' : 'Could not save: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setAsDefault() async {
    final android = Platform.isAndroid;
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Set as default PDF viewer'),
        content: Text(
          android
              ? 'Android opens its settings. Choose Default apps (or Opening links / Open by default), '
                    'then pick PDF Signer for PDF files.\n\n'
                    'Tip: when you open a PDF from Files, WhatsApp or email, you can also choose PDF Signer and tap "Always".'
              : 'Windows opens its Default apps settings. Choose PDF Signer, then set it for .pdf files.\n\n'
                    'Tip: you can also right-click a PDF, choose Open with, then Choose another app, '
                    'pick PDF Signer and tick "Always use this app".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
    if (go != true) return;
    try {
      await SystemIntegration.instance.openDefaultAppSettings();
    } catch (e) {
      _toast('Could not open settings: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final ref = _docRef;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          doc == null ? 'PDF Signer' : _fileName,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Open PDF',
            icon: const Icon(Icons.folder_open),
            onPressed: _busy ? null : _openPdf,
          ),
          if (doc != null) ...[
            IconButton(
              tooltip: 'Share PDF',
              icon: const Icon(Icons.share),
              onPressed: _busy ? null : () => _export(share: true),
            ),
            IconButton(
              tooltip: 'Save PDF',
              icon: const Icon(Icons.save_alt),
              onPressed: _busy ? null : () => _export(share: false),
            ),
          ],
          PopupMenuButton<String>(
            tooltip: 'More',
            enabled: !_busy,
            onSelected: (v) {
              switch (v) {
                case 'sigs':
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) =>
                        SignaturePicker(store: _store, manageOnly: true),
                  );
                case 'img2pdf':
                  _imagesToPdf();
                case 'pdf2img':
                  _pdfToImages();
                case 'passwords':
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => SavedPasswordsSheet(store: _passwords),
                  );
                case 'default':
                  _setAsDefault();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'sigs',
                child: ListTile(
                  leading: Icon(Icons.draw_outlined),
                  title: Text('My signatures'),
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem(
                value: 'img2pdf',
                child: ListTile(
                  leading: Icon(Icons.add_photo_alternate_outlined),
                  title: Text('Images to PDF'),
                ),
              ),
              PopupMenuItem(
                value: 'pdf2img',
                child: ListTile(
                  leading: Icon(Icons.photo_library_outlined),
                  title: Text('PDF to images'),
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem(
                value: 'passwords',
                child: ListTile(
                  leading: Icon(Icons.key_outlined),
                  title: Text('Password manager'),
                ),
              ),
              PopupMenuItem(
                value: 'default',
                child: ListTile(
                  leading: Icon(Icons.verified_outlined),
                  title: Text('Set as default PDF viewer'),
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: doc == null || _selected != null
          ? null
          : FloatingActionButton.extended(
              onPressed: _busy ? null : _chooseSignature,
              icon: const Icon(Icons.gesture),
              label: Text(_pending == null ? 'Sign' : 'Tap a page…'),
            ),
      bottomNavigationBar: _selected == null ? null : _editBar(_selected!),
      body: Stack(
        children: [
          if (doc == null || ref == null) _emptyState() else _pages(ref),
          if (doc != null && _selected == null) ...[
            Positioned(left: 12, bottom: 16, child: _zoomBar()),
            Positioned(top: 8, left: 0, right: 0, child: _pageChip(doc)),
          ],
          if (_busy) LinearProgressIndicator(value: _progress),
        ],
      ),
    );
  }

  Widget _emptyState() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.picture_as_pdf_outlined,
            size: 72,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          const Text('Open a PDF to view and sign it.'),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _openPdf,
            icon: const Icon(Icons.folder_open),
            label: const Text('Open PDF'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _busy ? null : _imagesToPdf,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Make a PDF from images'),
          ),
        ],
      ),
    ),
  );

  // ---------------------------------------------------------------------------
  // Viewer: smooth pinch zoom, double-tap zoom, zoom buttons, scroll thumb.
  // ---------------------------------------------------------------------------

  static const _sizing = PdfViewerSizeDelegateProviderSmart(
    minScale: 0.25,
    maxScale: 8,
  );

  /// Zoom at which the pages fill the width of the screen ("100%").
  double get _fitWidthZoom {
    if (!_viewer.isReady) return 1;
    final docW = _viewer.documentSize.width;
    return docW <= 0 ? 1 : _viewer.viewSize.width / docW;
  }

  Future<void> _zoomTo(double zoom, {Offset? at}) async {
    if (!_viewer.isReady) return;
    final z = zoom.clamp(_viewer.minScale, 8.0);
    if (at != null) {
      await _viewer.zoomOnLocalPosition(localPosition: at, newZoom: z);
    } else {
      final size = _viewer.viewSize;
      await _viewer.zoomOnLocalPosition(
        localPosition: Offset(size.width / 2, size.height / 2),
        newZoom: z,
      );
    }
  }

  Future<void> _zoomBy(double factor) => _zoomTo(_viewer.currentZoom * factor);

  bool _onViewerTap(
    BuildContext context,
    PdfViewerController controller,
    PdfViewerGeneralTapHandlerDetails d,
  ) {
    if (d.type == PdfViewerGeneralTapType.doubleTap) {
      if (_pending != null || _selected != null) return true;
      // Double-tap: zoom in on that spot, or back to fit width.
      final fit = _fitWidthZoom;
      _zoomTo(
        controller.currentZoom < fit * 1.4 ? fit * 2.5 : fit,
        at: d.localPosition,
      );
      return true;
    }
    if (d.type != PdfViewerGeneralTapType.tap) return false;
    if (_pending != null) {
      final hit = controller.getPdfPageHitTestResult(
        d.documentPosition,
        useDocumentLayoutCoordinates: true,
      );
      if (hit == null) {
        _toast('Tap on a page where the signature should go.');
        return true;
      }
      final page = hit.page;
      // Hit offsets are in PDF points from the bottom-left corner.
      _placeAt(
        page.pageNumber - 1,
        hit.offset.x / page.width,
        1 - hit.offset.y / page.height,
        Size(page.width, page.height),
      );
      return true;
    }
    if (_selected != null) {
      setState(() => _selected = null);
      return true;
    }
    return false;
  }

  Widget _pages(PdfDocumentRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final editing = _selected != null;
    return PdfViewer(
      ref,
      key: ObjectKey(ref),
      controller: _viewer,
      params: PdfViewerParams(
        backgroundColor: scheme.surfaceContainerHighest,
        margin: 12,
        sizeDelegateProvider: _sizing,
        // While a signature is selected, fingers move and resize it instead
        // of scrolling or zooming the pages; the current zoom is kept.
        panEnabled: !editing,
        scaleEnabled: !editing,
        textSelectionParams: const PdfTextSelectionParams(enabled: false),
        onGeneralTap: _onViewerTap,
        onPageChanged: (_) => setState(() {}),
        onViewerReady: (_, _) => setState(() {}),
        pageOverlaysBuilder: (context, pageRect, page) => [
          for (final p in _placements.where(
            (p) => p.page == page.pageNumber - 1,
          ))
            _placedSignature(p, pageRect.size),
        ],
        viewerOverlayBuilder: (context, size, handleLinkTap) => [
          // Drag the thumb on the right to jump through long documents.
          PdfViewerScrollThumb(
            controller: _viewer,
            orientation: ScrollbarOrientation.right,
            thumbSize: const Size(44, 32),
            thumbBuilder: (context, thumbSize, pageNumber, controller) =>
                Container(
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(16),
                    ),
                    boxShadow: const [
                      BoxShadow(color: Colors.black26, blurRadius: 4),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    pageNumber?.toString() ?? '',
                    style: TextStyle(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
          ),
        ],
      ),
    );
  }

  /// Zoom out / zoom level (tap: fit width) / zoom in.
  Widget _zoomBar() {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 3,
      color: scheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      child: ListenableBuilder(
        listenable: _viewer,
        builder: (context, _) {
          final pct = _viewer.isReady
              ? (_viewer.currentZoom / _fitWidthZoom * 100).round()
              : 100;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Zoom out',
                icon: const Icon(Icons.zoom_out),
                onPressed: () => _zoomBy(1 / 1.25),
              ),
              Tooltip(
                message: 'Fit to width',
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => _zoomTo(_fitWidthZoom),
                  child: SizedBox(
                    width: 56,
                    height: 40,
                    child: Center(
                      child: Text(
                        '$pct%',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Zoom in',
                icon: const Icon(Icons.zoom_in),
                onPressed: () => _zoomBy(1.25),
              ),
            ],
          );
        },
      ),
    );
  }

  /// "Page 3 of 12": tap to jump to a page.
  Widget _pageChip(PdfDocument doc) {
    final scheme = Theme.of(context).colorScheme;
    final current = _viewer.isReady ? (_viewer.pageNumber ?? 1) : 1;
    return Center(
      child: Material(
        elevation: 2,
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.92),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: doc.pages.length > 1 ? () => _goToPage(doc) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Text('Page $current of ${doc.pages.length}'),
          ),
        ),
      ),
    );
  }

  Future<void> _goToPage(PdfDocument doc) async {
    final text = TextEditingController();
    final n = await showDialog<int>(
      context: context,
      builder: (c) {
        void go() => Navigator.pop(c, int.tryParse(text.text.trim()));
        return AlertDialog(
          title: const Text('Go to page'),
          content: TextField(
            controller: text,
            autofocus: true,
            keyboardType: TextInputType.number,
            onSubmitted: (_) => go(),
            decoration: InputDecoration(
              labelText: 'Page (1 to ${doc.pages.length})',
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: go, child: const Text('Go')),
          ],
        );
      },
    );
    if (n == null || !_viewer.isReady) return;
    await _viewer.goToPage(pageNumber: n.clamp(1, doc.pages.length));
  }

  // ---------------------------------------------------------------------------
  // Conversions
  // ---------------------------------------------------------------------------

  Future<void> _imagesToPdf() async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty || !mounted) return;
    final picked = <PickedImage>[];
    for (final f in files) {
      picked.add(PickedImage(f.name, await f.readAsBytes()));
    }
    if (!mounted) return;
    final result =
        await showModalBottomSheet<(List<PickedImage>, ImagePageSize)>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => ImagesToPdfSheet(images: picked),
        );
    if (result == null) return;
    final (images, pageSize) = result;
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      final pdf = await imagesToPdf(
        [for (final i in images) i.bytes],
        pageSize,
        onProgress: (done) {
          if (mounted) setState(() => _progress = done / images.length);
        },
      );
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final name =
          'Images_${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}.pdf';
      setState(() {
        _busy = false;
        _progress = null;
      });
      await _loadPdf(pdf, name);
      if (_fileName == name) {
        _toast(
          'Made a ${images.length}-page PDF. Tap Save or Share to keep it.',
        );
      }
    } on FormatException {
      _toast(
        'One of the pictures could not be read. JPG, PNG, WEBP, GIF, BMP and TIFF work.',
      );
    } catch (e) {
      _toast('Could not make the PDF: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _pdfToImages() async {
    if (_doc == null) {
      await _openPdf();
      if (_doc == null || !mounted) return;
    }
    final bytes = _pdfBytes!;
    final options = await showModalBottomSheet<PdfToImagesOptions>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => PdfToImagesSheet(
        pageCount: _doc!.pages.length,
        hasSignatures: _placements.isNotEmpty,
      ),
    );
    if (options == null || !mounted) return;
    String? folder;
    if (!options.share && !Platform.isAndroid) {
      final dir = await FilePicker.pickDirectory(
        dialogTitle: 'Choose a folder for the pictures',
      );
      if (dir == null) return;
      folder = dir.toFilePath();
    }
    setState(() {
      _selected = null;
      _busy = true;
      _progress = 0;
    });
    final base = _outName.substring(0, _outName.length - 4);
    final shared = <XFile>[];
    var count = 0;
    String where = '';
    try {
      // Signatures placed but not saved yet are included in the pictures.
      final source = _placements.isEmpty
          ? bytes
          : await exportPdf(
              bytes,
              _placements,
              Compression.none,
              password: _password,
            );
      final tmp = options.share ? await getTemporaryDirectory() : null;
      await pdfToImages(
        source,
        baseName: base,
        format: options.format,
        quality: options.quality,
        password: _password,
        onPage: (image, i, total) async {
          if (tmp != null) {
            final f = File('${tmp.path}${Platform.pathSeparator}${image.name}');
            await f.writeAsBytes(image.bytes, flush: true);
            shared.add(XFile(f.path, mimeType: image.mime, name: image.name));
          } else {
            where = await ImageSaver.save(image, folder: folder);
          }
          count++;
          if (mounted) setState(() => _progress = (i + 1) / total);
        },
      );
      if (options.share) {
        await SharePlus.instance.share(
          ShareParams(files: shared, subject: '$base pictures'),
        );
      } else {
        _toast(
          'Saved $count ${count == 1 ? 'picture' : 'pictures'} to $where.',
        );
      }
    } catch (e) {
      _toast(
        count == 0 && Platform.isAndroid && !options.share
            ? 'Could not save to the gallery ($e). Try Share instead.'
            : 'Could not convert: $e',
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  static const double _minW = 0.12;

  /// Sets the width (fraction of page width), keeping the signature on the page.
  void _resize(Placement p, double w, Size page) {
    final maxByWidth = 1.0 - p.x;
    final maxByHeight = (1.0 - p.y) * page.height / (p.aspect * page.width);
    p.w = w.clamp(
      _minW,
      [
        maxByWidth,
        maxByHeight,
        1.0,
      ].reduce((a, b) => a < b ? a : b).clamp(_minW, 1.0),
    );
  }

  void _move(Placement p, Offset deltaPx, Size page) {
    final hFrac = p.w * p.aspect * page.width / page.height;
    p.x = (p.x + deltaPx.dx / page.width).clamp(
      0.0,
      (1.0 - p.w).clamp(0.0, 1.0),
    );
    p.y = (p.y + deltaPx.dy / page.height).clamp(
      0.0,
      (1.0 - hFrac).clamp(0.0, 1.0),
    );
  }

  void _delete(Placement p) => setState(() {
    _placements.remove(p);
    if (_selected == p) _selected = null;
  });

  /// Bar shown at the bottom while a signature is selected: big, obvious buttons.
  Widget _editBar(Placement p) {
    final scheme = Theme.of(context).colorScheme;
    Size pageSize() {
      final page = _doc!.pages[p.page];
      return Size(page.width, page.height);
    }

    return Material(
      elevation: 8,
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: _barButton(
                  Icons.delete_outline,
                  'Delete',
                  () => _delete(p),
                  color: scheme.error,
                ),
              ),
              Expanded(
                child: _barButton(
                  Icons.remove_circle_outline,
                  'Smaller',
                  () => setState(() => _resize(p, p.w * 0.85, pageSize())),
                ),
              ),
              Expanded(
                child: _barButton(
                  Icons.add_circle_outline,
                  'Bigger',
                  () => setState(() => _resize(p, p.w * 1.15, pageSize())),
                ),
              ),
              Expanded(
                child: _barButton(
                  Icons.check_circle,
                  'Done',
                  () => setState(() => _selected = null),
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _barButton(
    IconData icon,
    String label,
    VoidCallback onTap, {
    Color? color,
  }) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 28, color: color),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );

  Widget _placedSignature(Placement p, Size page) {
    final w = p.w * page.width;
    final h = w * p.aspect;
    final selected = identical(_selected, p);
    final scheme = Theme.of(context).colorScheme;
    // Extra invisible margin so a thin signature is still easy to touch.
    const grab = 18.0;
    const handle = 36.0;
    return Positioned(
      left: p.x * page.width - grab,
      top: p.y * page.height - grab,
      width: w + grab * 2,
      height: h + grab * 2,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Tap to select, drag to move, pinch (two fingers) to resize.
          Positioned.fill(
            child: Listener(
              onPointerDown: (_) {
                if (!selected) setState(() => _selected = p);
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _selected = p),
                onScaleStart: (_) {
                  _pinchStartW = p.w;
                  if (!selected) setState(() => _selected = p);
                },
                onScaleUpdate: (d) => setState(() {
                  if (d.pointerCount > 1) {
                    _resize(p, _pinchStartW * d.scale, page);
                  }
                  _move(p, d.focalPointDelta, page);
                }),
                child: MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: Padding(
                    padding: const EdgeInsets.all(grab),
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: selected
                              ? scheme.primary
                              : scheme.primary.withValues(alpha: 0.35),
                          width: selected ? 2 : 1,
                        ),
                      ),
                      child: Image.memory(
                        p.png,
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (selected) ...[
            // Delete: big red button on the top-left corner, away from the resize handle.
            Positioned(
              left: grab - handle / 2,
              top: grab - handle / 2,
              child: _circleButton(
                icon: Icons.close,
                color: scheme.error,
                tooltip: 'Delete signature',
                onTap: () => _delete(p),
              ),
            ),
            // Resize: big handle on the bottom-right corner; drag it.
            Positioned(
              right: grab - handle / 2,
              bottom: grab - handle / 2,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => setState(() {
                  // Follow the finger diagonally, keeping the aspect ratio.
                  final dwPx = (d.delta.dx + d.delta.dy / p.aspect) / 2;
                  _resize(p, p.w + dwPx / page.width, page);
                }),
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeDownRight,
                  child: _circleButton(
                    icon: Icons.open_in_full,
                    color: scheme.primary,
                    tooltip: 'Drag to resize',
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _circleButton({
    required IconData icon,
    required Color color,
    required String tooltip,
    VoidCallback? onTap,
  }) {
    const size = 36.0;
    final circle = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Icon(icon, size: 20, color: Colors.white),
    );
    return Tooltip(
      message: tooltip,
      child: onTap == null
          ? circle
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: circle,
            ),
    );
  }
}

/// Bottom sheet listing saved signatures, with buttons to draw a new one or
/// load one from an image file (PNG/JPG). Tapping a signature returns it.
class SignaturePicker extends StatefulWidget {
  const SignaturePicker({
    super.key,
    required this.store,
    this.manageOnly = false,
  });
  final SignatureStore store;
  final bool manageOnly;

  @override
  State<SignaturePicker> createState() => _SignaturePickerState();
}

class _SignaturePickerState extends State<SignaturePicker> {
  List<SavedSignature>? _items;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final items = await widget.store.list();
    if (mounted) setState(() => _items = items);
  }

  Future<void> _draw() async {
    final png = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        builder: (_) => const DrawSignaturePage(),
        fullscreenDialog: true,
      ),
    );
    if (png == null) return;
    await widget.store.add(png);
    if (!widget.manageOnly && mounted) {
      Navigator.of(context).pop(png);
    } else {
      _reload();
    }
  }

  Future<void> _import() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg'],
    );
    if (files.isEmpty) return;
    final f = files.first;
    final bytes = await f.readAsBytes();
    final ext = (f.extension ?? 'png').toLowerCase();
    await widget.store.add(bytes, extension: ext == 'jpeg' ? 'jpg' : ext);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.manageOnly ? 'My signatures' : 'Choose a signature',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _draw,
                  icon: const Icon(Icons.gesture),
                  label: const Text('Draw new'),
                ),
                OutlinedButton.icon(
                  onPressed: _import,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Load from image'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (items == null)
              const Center(child: CircularProgressIndicator())
            else if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No saved signatures yet. Draw one or load an image.',
                  textAlign: TextAlign.center,
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.5,
                ),
                child: GridView.builder(
                  shrinkWrap: true,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    childAspectRatio: 2,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final s = items[i];
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      color: Colors.white,
                      child: InkWell(
                        onTap: widget.manageOnly
                            ? null
                            : () => Navigator.of(context).pop(s.bytes),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Image.memory(
                                  s.bytes,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            Positioned(
                              right: 0,
                              top: 0,
                              child: IconButton(
                                tooltip: 'Delete',
                                icon: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.black54,
                                ),
                                onPressed: () async {
                                  await widget.store.delete(s);
                                  _reload();
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Asks how much to compress the PDF before saving or sharing.
class CompressionSheet extends StatefulWidget {
  const CompressionSheet({
    super.key,
    required this.share,
    required this.originalSize,
  });
  final bool share;
  final int originalSize;

  @override
  State<CompressionSheet> createState() => _CompressionSheetState();
}

class _CompressionSheetState extends State<CompressionSheet> {
  Compression _choice = Compression.standard;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                widget.share ? 'Share PDF' : 'Save PDF',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                'File size now: ${formatSize(widget.originalSize)}. Choose compression:',
              ),
            ),
            RadioGroup<Compression>(
              groupValue: _choice,
              onChanged: (v) => setState(() => _choice = v ?? _choice),
              child: Column(
                children: [
                  for (final c in Compression.values)
                    RadioListTile<Compression>(
                      value: c,
                      title: Text(c.label),
                      subtitle: Text(c.description),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(context, _choice),
                icon: Icon(widget.share ? Icons.share : Icons.save_alt),
                label: Text(widget.share ? 'Share' : 'Save'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
