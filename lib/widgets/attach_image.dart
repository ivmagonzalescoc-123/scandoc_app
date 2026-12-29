import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/attachments.dart';
import '../services/scanner.dart' show pickPhoto;
import '../state/documents_store.dart';
import '../state/id_photo_store.dart';
import 'common.dart';
import 'glass.dart';

/// Lets someone choose a picture to put on a page: from the gallery, or an ID
/// photo or ID card that was made in ScanDoc. Null if they changed their mind.
Future<Attachment?> chooseAttachment(BuildContext context) async {
  final store = context.read<DocumentsStore>();
  final make = await showGlassSheet<Future<Attachment?> Function()>(
    context,
    title: 'Attach an image',
    builder: (_) => [_Choices(store)],
  );
  if (make == null || !context.mounted) return null;
  try {
    return await make();
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not open the image', '$e');
    return null;
  }
}

class _Choices extends StatefulWidget {
  const _Choices(this.store);

  final DocumentsStore store;

  @override
  State<_Choices> createState() => _ChoicesState();
}

class _ChoicesState extends State<_Choices> {
  /// Null while they are being looked for.
  List<KeptIdPhoto>? _photos;

  /// The others are in their own tab.
  static const _mostPhotos = 20;
  List<CardPage>? _cards;

  @override
  void initState() {
    super.initState();
    _find();
  }

  Future<void> _find() async {
    final DocumentsStore(:documents, :storage, :idPhotos) = widget.store;
    final photos = (await idPhotos.load()).take(_mostPhotos).toList();
    if (!mounted) return;
    setState(() => _photos = photos);
    // These take longer: each page has to be opened.
    final cards = await scannedCards(documents, storage);
    if (!mounted) return _letGo(cards);
    setState(() => _cards = cards);
  }

  @override
  void dispose() {
    _letGo(_cards ?? const []);
    super.dispose();
  }

  static void _letGo(List<CardPage> cards) {
    for (final page in cards) {
      page.small.dispose();
    }
  }

  void _use(Future<Attachment?> Function() make) => Navigator.pop(context, make);

  Future<void> _delete(KeptIdPhoto photo) async {
    final ok = await confirm(
      context,
      title: 'Delete this photo?',
      body: 'It goes away under “ID photos” too, with the photo you took. Pages that have it keep it, and so does your '
          'gallery.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _photos = [for (final p in _photos!) if (p != photo) p]);
    await widget.store.idPhotos.remove(photo);
  }

  @override
  Widget build(BuildContext context) {
    final photos = _photos, cards = _cards;
    final muted = TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: const Text('From your gallery'),
          subtitle: const Text('Any photo or picture on this phone'),
          onTap: () => _use(() async {
            final photo = await pickPhoto();
            return photo == null ? null : attachPhoto(photo);
          }),
        ),
        if (photos == null || cards == null)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3))),
          ),
        if (photos != null && photos.isNotEmpty) ...[
          _title('Your ID photos'),
          SizedBox(
            height: 152,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final (i, photo) in photos.indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Column(
                      children: [
                        _Choice(
                          label: 'Use ID photo ${i + 1}',
                          onTap: () => _use(() => attachIdPhoto(photo)),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 72),
                            child: Image.file(photo.file, height: 104, cacheHeight: 312),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete ID photo ${i + 1}',
                          icon: const Icon(Icons.delete_outline),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _delete(photo),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (cards != null && cards.isNotEmpty) ...[
          _title('Scanned ID cards'),
          SizedBox(
            height: 104,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final (i, (page, card)) in [
                  for (final page in cards)
                    for (final card in page.cards) (page, card),
                ].indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: _Choice(
                      label: 'Use ID card ${i + 1}',
                      onTap: () => _use(() => cutCard(page, card)),
                      child: AspectRatio(
                        aspectRatio: card.width * page.small.width / (card.height * page.small.height),
                        child: CustomPaint(painter: _CardPainter(page.small, card)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Text(
            photos != null && cards != null && photos.isEmpty && cards.isEmpty
                ? 'ID photos and ID cards that you make in ScanDoc will be here too.'
                : 'After choosing, drag the image to its place. With two fingers you can resize and turn it.',
            style: muted,
          ),
        ),
      ],
    );
  }

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
      );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.onTap, required this.child});

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          child: ClipRRect(borderRadius: BorderRadius.circular(8), child: child),
        ),
      );
}

/// Only the card, out of its page.
class _CardPainter extends CustomPainter {
  const _CardPainter(this.page, this.card);

  final ui.Image page;
  final Rect card;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(
        page,
        Rect.fromLTRB(
          card.left * page.width,
          card.top * page.height,
          card.right * page.width,
          card.bottom * page.height,
        ),
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.medium,
      );

  @override
  bool shouldRepaint(_CardPainter old) => old.page != page || old.card != card;
}
