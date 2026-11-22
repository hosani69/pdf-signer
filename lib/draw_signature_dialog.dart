import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:signature/signature.dart';

/// Full-screen pad where the user draws a signature with finger, pen or mouse.
/// Returns the drawing as a transparent PNG, cropped to the ink.
class DrawSignaturePage extends StatefulWidget {
  const DrawSignaturePage({super.key});

  @override
  State<DrawSignaturePage> createState() => _DrawSignaturePageState();
}

class _DrawSignaturePageState extends State<DrawSignaturePage> {
  static const _inkColors = [
    Colors.black,
    Color(0xFF0D47A1),
    Color(0xFFB71C1C),
  ];
  Color _ink = _inkColors.first;
  late SignatureController _controller = _newController();

  SignatureController _newController([List<Point>? points]) =>
      SignatureController(
        penStrokeWidth: 3.5,
        penColor: _ink,
        strokeCap: StrokeCap.round,
        strokeJoin: StrokeJoin.round,
        points: points,
      );

  void _setInk(Color c) {
    setState(() {
      _ink = c;
      final old = _controller;
      _controller = _newController(old.points);
      old.dispose();
    });
  }

  Future<void> _done() async {
    if (_controller.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Draw your signature first.')),
      );
      return;
    }
    final Uint8List? png = await _controller.toPngBytes();
    if (mounted) Navigator.of(context).pop(png);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Draw signature'),
        actions: [
          IconButton(
            tooltip: 'Undo',
            icon: const Icon(Icons.undo),
            onPressed: () => _controller.undo(),
          ),
          IconButton(
            tooltip: 'Clear',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _controller.clear(),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _done,
            icon: const Icon(Icons.check),
            label: const Text('Save'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Text('Ink:'),
                  const SizedBox(width: 8),
                  for (final c in _inkColors)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: InkWell(
                        onTap: () => _setInk(c),
                        customBorder: const CircleBorder(),
                        child: CircleAvatar(
                          radius: 14,
                          backgroundColor: c,
                          child: _ink == c
                              ? const Icon(
                                  Icons.check,
                                  size: 16,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                  const Spacer(),
                  Text(
                    'Sign inside the box',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Signature(
                    key: ObjectKey(_controller),
                    controller: _controller,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
