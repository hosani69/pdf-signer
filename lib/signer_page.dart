import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'draw_signature_dialog.dart';
import 'incoming.dart';
import 'pdf_export.dart';
import 'signature_store.dart';

class SignerPage extends StatefulWidget {
  const SignerPage({super.key});

  @override
  State<SignerPage> createState() => _SignerPageState();
}

class _SignerPageState extends State<SignerPage> {
  final _store = SignatureStore();
  PdfDocument? _doc;
  Uint8List? _pdfBytes;
  String _fileName = '';
  final List<Placement> _placements = [];
  Uint8List? _pending; // signature waiting to be placed with a tap
  double _pendingAspect = 0.4;
  bool _busy = false;
  Placement? _selected; // signature currently being edited
  double _pinchStartW = 0;
  final _zoom = TransformationController();
  final _listKey = GlobalKey();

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
    _zoom.dispose();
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
      final doc = await PdfDocument.openData(
        Uint8List.fromList(bytes),
        sourceName: name,
      );
      _doc?.dispose();
      setState(() {
        _doc = doc;
        _pdfBytes = bytes;
        _fileName = name;
        _placements.clear();
        _pending = null;
        _selected = null;
        _zoom.value = Matrix4.identity();
      });
    } catch (e) {
      _toast('Could not open this PDF: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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

  void _placeAt(int pageIndex, Offset local, Size pageSize) {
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
          x: (local.dx / pageSize.width - w / 2).clamp(0.0, 1.0 - w),
          y: (local.dy / pageSize.height - h / 2).clamp(
            0.0,
            (1.0 - h).clamp(0.0, 1.0),
          ),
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
      final out = await exportPdf(bytes, _placements, compression);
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
            onSelected: (v) {
              if (v == 'sigs') {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  showDragHandle: true,
                  builder: (_) =>
                      SignaturePicker(store: _store, manageOnly: true),
                );
              } else if (v == 'default') {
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
              onPressed: _chooseSignature,
              icon: const Icon(Icons.gesture),
              label: Text(_pending == null ? 'Sign' : 'Tap a page…'),
            ),
      bottomNavigationBar: _selected == null ? null : _editBar(_selected!),
      body: Stack(
        children: [
          if (doc == null) _emptyState() else _pages(doc),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }

  Widget _emptyState() => Center(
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
          onPressed: _openPdf,
          icon: const Icon(Icons.folder_open),
          label: const Text('Open PDF'),
        ),
      ],
    ),
  );

  Widget _pages(PdfDocument doc) {
    final list = ListView.builder(
      // The key keeps the scroll position when the zoom wrapper below changes.
      key: _listKey,
      // While a signature is selected, one-finger drags move it instead of scrolling.
      physics: _selected != null ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
      itemCount: doc.pages.length,
      itemBuilder: (context, i) {
        final page = doc.pages[i];
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AspectRatio(
                aspectRatio: page.width / page.height,
                child: LayoutBuilder(
                  builder: (context, c) =>
                      _pageWithSignatures(doc, i, c.biggest),
                ),
              ),
            ),
          ),
        );
      },
    );
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      // Pinch / ctrl+scroll zooms the pages, but only while no signature is
      // selected: then two fingers resize the signature instead, so the
      // zoom gesture is removed and the current zoom is just kept as is.
      child: _selected == null
          ? InteractiveViewer(
              transformationController: _zoom,
              panEnabled: false,
              minScale: 1,
              maxScale: 4,
              child: list,
            )
          : ClipRect(
              child: Transform(transform: _zoom.value, child: list),
            ),
    );
  }

  Widget _pageWithSignatures(PdfDocument doc, int index, Size size) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) {
        if (_pending != null) {
          _placeAt(index, d.localPosition, size);
        } else if (_selected != null) {
          setState(() => _selected = null);
        }
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Material(
              elevation: 2,
              color: Colors.white,
              child: PdfPageView(document: doc, pageNumber: index + 1),
            ),
          ),
          for (final p in _placements.where((p) => p.page == index))
            _placedSignature(p, size),
        ],
      ),
    );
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
