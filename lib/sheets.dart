import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'convert.dart';
import 'password_store.dart';

/// The password manager: every password here is tried automatically on any
/// locked PDF before the app asks. Add, rename, change, show or remove them.
class SavedPasswordsSheet extends StatefulWidget {
  const SavedPasswordsSheet({super.key, required this.store});
  final PasswordStore store;

  @override
  State<SavedPasswordsSheet> createState() => _SavedPasswordsSheetState();
}

class _SavedPasswordsSheetState extends State<SavedPasswordsSheet> {
  List<SavedPassword>? _items;
  final _shown = <String>{}; // keys whose password is visible

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final items = await widget.store.list();
    if (mounted) setState(() => _items = items);
  }

  void _toast(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  /// Dialog to add a password, or edit [existing].
  Future<void> _edit([SavedPassword? existing]) async {
    final label = TextEditingController(text: existing?.label ?? '');
    final password = TextEditingController(text: existing?.password ?? '');
    var hidden = existing == null;
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) {
          void submit() {
            if (password.text.isEmpty) return;
            Navigator.pop(c, (label.text, password.text));
          }

          return AlertDialog(
            title: Text(existing == null ? 'Add password' : 'Edit password'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: label,
                  autofocus: existing == null,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Name (optional)',
                    hintText: 'e.g. Bank statements',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: password,
                  obscureText: hidden,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: hidden ? 'Show password' : 'Hide password',
                      icon: Icon(
                        hidden ? Icons.visibility : Icons.visibility_off,
                      ),
                      onPressed: () => setDialog(() => hidden = !hidden),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Cancel'),
              ),
              FilledButton(onPressed: submit, child: const Text('Save')),
            ],
          );
        },
      ),
    );
    if (result == null) return;
    final (name, pw) = result;
    if (existing == null) {
      final added = await widget.store.add(name, pw);
      if (!added) _toast('That password is already saved.');
    } else {
      await widget.store.update(existing, label: name, password: pw);
    }
    _reload();
  }

  Future<void> _delete(SavedPassword p) async {
    await widget.store.forget(p.key);
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Removed "${p.label}".'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              await widget.store.update(p);
              _reload();
            },
          ),
        ),
      );
  }

  Future<void> _forgetAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remove all saved passwords?'),
        content: const Text(
          'Protected PDFs will ask for their password again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remove all'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.forgetAll();
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Password manager',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            const Text(
              'When you open a locked PDF, every password here is tried '
              'automatically before you are asked. Stored encrypted on this '
              'device only.',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _edit,
              icon: const Icon(Icons.add),
              label: const Text('Add password'),
            ),
            const SizedBox(height: 8),
            if (items == null)
              const Center(child: CircularProgressIndicator())
            else if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No saved passwords yet. Add one here, or tick "Remember '
                  'password" when a locked PDF asks for one.',
                  textAlign: TextAlign.center,
                ),
              )
            else ...[
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.5,
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final p in items)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          p.manual ? Icons.key_outlined : Icons.lock_outline,
                        ),
                        title: Text(p.label, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          _shown.contains(p.key)
                              ? p.password
                              : '•' * p.password.length.clamp(6, 12),
                          style: TextStyle(
                            fontFamily: 'monospace',
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        onTap: () => _edit(p),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: _shown.contains(p.key)
                                  ? 'Hide password'
                                  : 'Show password',
                              icon: Icon(
                                _shown.contains(p.key)
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                              ),
                              onPressed: () => setState(
                                () => _shown.contains(p.key)
                                    ? _shown.remove(p.key)
                                    : _shown.add(p.key),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Remove password',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _delete(p),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                'Tap a password to rename or change it.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _forgetAll,
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('Remove all'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A picture chosen for "Images to PDF".
class PickedImage {
  PickedImage(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// Lets the user put the chosen pictures in order and pick a page size.
/// Returns the ordered pictures and the page size.
class ImagesToPdfSheet extends StatefulWidget {
  const ImagesToPdfSheet({super.key, required this.images});
  final List<PickedImage> images;

  @override
  State<ImagesToPdfSheet> createState() => _ImagesToPdfSheetState();
}

class _ImagesToPdfSheetState extends State<ImagesToPdfSheet> {
  late final List<PickedImage> _images = [...widget.images];
  ImagePageSize _size = ImagePageSize.a4;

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
                'Images to PDF',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                _images.length > 1
                    ? '${_images.length} pictures, one per page. Drag ☰ to change the order.'
                    : '1 picture.',
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.4,
              ),
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                itemCount: _images.length,
                onReorderItem: (from, to) => setState(() {
                  _images.insert(to, _images.removeAt(from));
                }),
                itemBuilder: (context, i) {
                  final im = _images[i];
                  return ListTile(
                    key: ObjectKey(im),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.memory(
                        im.bytes,
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        cacheWidth: 96,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.image_outlined, size: 48),
                      ),
                    ),
                    title: Text(
                      'Page ${i + 1}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(im.name, overflow: TextOverflow.ellipsis),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_images.length > 1)
                          IconButton(
                            tooltip: 'Remove',
                            icon: const Icon(Icons.close),
                            onPressed: () =>
                                setState(() => _images.removeAt(i)),
                          ),
                        if (_images.length > 1)
                          ReorderableDragStartListener(
                            index: i,
                            child: const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.drag_handle),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const Divider(),
            RadioGroup<ImagePageSize>(
              groupValue: _size,
              onChanged: (v) => setState(() => _size = v ?? _size),
              child: Column(
                children: [
                  for (final s in ImagePageSize.values)
                    RadioListTile<ImagePageSize>(
                      value: s,
                      title: Text(s.label),
                      subtitle: Text(s.description),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(context, (_images, _size)),
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('Make PDF'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PdfToImagesOptions {
  PdfToImagesOptions(this.format, this.quality, this.share);
  final ImageFormatChoice format;
  final ImageQuality quality;
  final bool share;
}

/// Asks how to turn the open PDF into pictures, and whether to save or share them.
class PdfToImagesSheet extends StatefulWidget {
  const PdfToImagesSheet({
    super.key,
    required this.pageCount,
    required this.hasSignatures,
  });
  final int pageCount;
  final bool hasSignatures;

  @override
  State<PdfToImagesSheet> createState() => _PdfToImagesSheetState();
}

class _PdfToImagesSheetState extends State<PdfToImagesSheet> {
  ImageFormatChoice _format = ImageFormatChoice.jpg;
  ImageQuality _quality = ImageQuality.normal;

  @override
  Widget build(BuildContext context) {
    final android = Theme.of(context).platform == TargetPlatform.android;
    final pages = widget.pageCount == 1
        ? 'The page'
        : 'Each of the ${widget.pageCount} pages';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'PDF to images',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                '$pages becomes a picture.'
                '${widget.hasSignatures ? ' Signatures you placed are included.' : ''}',
              ),
            ),
            RadioGroup<ImageFormatChoice>(
              groupValue: _format,
              onChanged: (v) => setState(() => _format = v ?? _format),
              child: Column(
                children: [
                  for (final f in ImageFormatChoice.values)
                    RadioListTile<ImageFormatChoice>(
                      value: f,
                      title: Text(f.label),
                      subtitle: Text(f.description),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: SegmentedButton<ImageQuality>(
                segments: [
                  for (final q in ImageQuality.values)
                    ButtonSegment(value: q, label: Text(q.label)),
                ],
                selected: {_quality},
                onSelectionChanged: (s) => setState(() => _quality = s.first),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.pop(
                        context,
                        PdfToImagesOptions(_format, _quality, true),
                      ),
                      icon: const Icon(Icons.share),
                      label: const Text('Share'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(
                        context,
                        PdfToImagesOptions(_format, _quality, false),
                      ),
                      icon: const Icon(Icons.download),
                      label: Text(android ? 'Save to gallery' : 'Save'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
