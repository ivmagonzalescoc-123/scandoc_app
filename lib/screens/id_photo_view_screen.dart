import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/id_photo.dart';
import '../services/pixels.dart';
import '../services/storage.dart' show openImage;
import '../state/documents_store.dart';
import '../state/id_photo_store.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/id_photo_actions.dart';
import '../widgets/id_photo_tile.dart';
import '../widgets/segments.dart';

/// One ID photo, large: how it looks now, or as it was taken. Saving, editing and
/// deleting start here. Pops with the ID of a document if a sheet was made.
class IdPhotoViewScreen extends StatefulWidget {
  const IdPhotoViewScreen(this.photo, {super.key});

  final KeptIdPhoto photo;

  @override
  State<IdPhotoViewScreen> createState() => _IdPhotoViewScreenState();
}

class _IdPhotoViewScreenState extends State<IdPhotoViewScreen> {
  late final IdPhotoStore _store = context.read<DocumentsStore>().idPhotos;

  /// As it is after the last change. It stays here while the page closes after
  /// deleting it.
  late KeptIdPhoto _photo = widget.photo;
  bool _asTaken = false;

  Future<void> _edit() => requirePremium(context, 'Editing ID photos', () async {
        final navigator = Navigator.of(context);
        final doc = await editIdPhoto(context, _photo);
        if (!mounted) return;
        if (doc != null) return navigator.pop(doc.id);
        setState(() => _asTaken = false);
      });

  /// The photo is kept as large as it is saved, so nothing has to be made again.
  Future<void> _save() async {
    final photo = _photo;
    await saveIdPhoto(
      context,
      isSeeThrough: photo.isSeeThrough,
      make: (format) async {
        final bytes = await photo.file.readAsBytes();
        if (format == (photo.isSeeThrough ? PhotoFormat.png : PhotoFormat.jpg)) return bytes;
        final image = await openImage(bytes);
        try {
          return await singlePhoto(
            photo.plan?.size.single ?? _sizeOf(photo, image.width / image.height),
            (canvas, place) => canvas.drawImageRect(image, wholeOf(image), place, smoothly),
            format: format,
          );
        } finally {
          image.dispose();
        }
      },
    );
  }

  /// Photos from before version 0.11 only say how wide they are.
  static PhotoSize _sizeOf(KeptIdPhoto photo, double aspect) => PhotoSize.values.firstWhere(
        (size) => (size.width - photo.width).abs() < 1 && (size.aspect - aspect).abs() < 0.01,
        orElse: () => PhotoSize.twoInch,
      );

  void _delete() {
    final photo = _photo, store = _store, messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    store.remove(photo).ignore();
    showUndo(messenger, 'ID photo deleted', () => store.putBack(photo).ignore());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _store,
        builder: (context, _) {
          for (final photo in _store.photos ?? const <KeptIdPhoto>[]) {
            if (photo.id == widget.photo.id) _photo = photo;
          }
          return _page(context, _photo);
        },
      );

  Widget _page(BuildContext context, KeptIdPhoto photo) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final locked = !context.watch<MembershipStore>().hasFullAccess;
    return AppScaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(photo.plan?.size.label ?? 'ID photo', maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              MaterialLocalizations.of(context).formatShortDate(photo.madeAt),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, letterSpacing: 0, color: muted),
            ),
          ],
        ),
        actions: [
          IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline), tooltip: 'Delete'),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: InteractiveViewer(
                maxScale: 6,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
                  child: Center(
                    child: Semantics(
                      image: true,
                      label: _asTaken ? 'The original photo' : 'The finished ID photo',
                      child: _asTaken
                          ? Image.file(photo.taken, gaplessPlayback: true, excludeFromSemantics: true)
                          : IdPhotoPrint(photo),
                    ),
                  ),
                ),
              ),
            ),
            if (photo.canEdit)
              Segments<bool>(
                choices: const {false: 'Finished', true: 'Original'},
                selected: _asTaken,
                onChanged: (original) => setState(() => _asTaken = original),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  'An older ScanDoc made this photo and kept no original, so it can’t be edited.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: muted),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _save,
                      child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Save photo')),
                    ),
                  ),
                  if (photo.canEdit)
                    Expanded(
                      child: FilledButton(
                        onPressed: _edit,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 8,
                            children: [const Text('Edit'), if (locked) const PremiumLock()],
                          ),
                        ),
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
