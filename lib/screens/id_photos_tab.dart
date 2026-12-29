import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/documents_store.dart';
import '../state/id_photo_store.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import '../widgets/document_lock_dialogs.dart';
import '../widgets/id_photo_actions.dart';
import '../widgets/id_photo_tile.dart';
import 'document_screen.dart';
import 'id_photo_view_screen.dart';

/// The ID photos that were made here, to look at, change and save again. Making
/// and changing them is Premium. What someone has stays theirs without it too.
class IdPhotosTab extends StatefulWidget {
  const IdPhotosTab({super.key});

  @override
  State<IdPhotosTab> createState() => _IdPhotosTabState();
}

class _IdPhotosTabState extends State<IdPhotosTab> {
  late final IdPhotoStore _store = context.read<DocumentsStore>().idPhotos;

  @override
  void initState() {
    super.initState();
    _store.load();
  }

  Future<void> _new() => requirePremium(context, 'The ID photo maker', () async {
        final doc = await makeIdPhoto(context);
        if (doc != null && mounted) await _openSheet(doc);
      });

  Future<void> _open(KeptIdPhoto photo) async {
    final store = context.read<DocumentsStore>();
    final id = await Navigator.of(context).push(
      MaterialPageRoute<String>(builder: (_) => IdPhotoViewScreen(photo)),
    );
    final doc = id == null ? null : store.byId(id);
    if (doc != null && mounted) await _openSheet(doc);
  }

  /// A sheet to print is a document.
  Future<void> _openSheet(ScanDocument doc) =>
      withDocument(context, doc, (doc) => openPage<void>(context, DocumentScreen(docId: doc.id)));

  @override
  Widget build(BuildContext context) => SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _store,
          builder: (context, _) {
            final photos = _store.photos;
            return CustomScrollView(
              key: const PageStorageKey('ID photos'),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 0),
                  sliver: SliverToBoxAdapter(
                    child: ConstrainedBox(
                      // As high with the button as without it.
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        children: [
                          Expanded(child: Text('ID photos', style: Theme.of(context).textTheme.headlineMedium)),
                          if (photos != null && photos.isNotEmpty) _AddButton(onTap: _new),
                        ],
                      ),
                    ),
                  ),
                ),
                if (photos == null)
                  const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
                else if (photos.isEmpty)
                  SliverFillRemaining(hasScrollBody: false, child: _Empty(onTap: _new))
                else
                  for (final (month, some) in _months(photos)) ...[
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          MaterialLocalizations.of(context).formatMonthYear(month),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
                    _rows(some),
                  ],
                SliverPadding(padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom)),
              ],
            );
          },
        ),
      );

  /// The photos of each month, the newest month first.
  static List<(DateTime, List<KeptIdPhoto>)> _months(List<KeptIdPhoto> photos) {
    final months = <DateTime, List<KeptIdPhoto>>{};
    for (final photo in photos) {
      (months[DateTime(photo.madeAt.year, photo.madeAt.month)] ??= []).add(photo);
    }
    return [for (final MapEntry(:key, :value) in months.entries) (key, value)];
  }

  /// Photos stand on one line, whatever their shape. A row is only as high as the
  /// highest one in it.
  Widget _rows(List<KeptIdPhoto> photos) => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverLayoutBuilder(
          builder: (_, area) {
            final across = math.max(3, area.crossAxisExtent ~/ 150);
            return SliverList.builder(
              itemCount: (photos.length / across).ceil(),
              itemBuilder: (_, row) => Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 16,
                  children: [
                    for (var i = row * across; i < (row + 1) * across; i++)
                      Expanded(
                        child: i < photos.length
                            ? IdPhotoTile(photos[i], key: ValueKey(photos[i].id), onTap: () => _open(photos[i]))
                            : const SizedBox(),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );
}

const _make = 'Make an ID photo';

class _AddButton extends StatelessWidget {
  const _AddButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Stack(
        clipBehavior: Clip.none,
        children: [
          IconButton.filled(onPressed: onTap, icon: const Icon(Icons.add), tooltip: _make),
          if (!context.watch<MembershipStore>().hasFullAccess)
            const Positioned(top: 2, right: 0, child: IgnorePointer(child: PremiumLock())),
        ],
      );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: EdgeInsets.fromLTRB(40, 16, 40, 48 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.portrait, size: 52, color: muted),
          const SizedBox(height: 16),
          Text('No ID photos yet', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            'Photos you make stay here, so you can change them later.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, height: 1.35),
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: onTap,
            style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(0, 50)),
              padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 24)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                const Flexible(child: Text(_make, textAlign: TextAlign.center)),
                if (!context.watch<MembershipStore>().hasFullAccess) const PremiumLock(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
