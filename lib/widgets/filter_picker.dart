import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/documents_store.dart';
import '../theme.dart';
import 'common.dart';

const filterLabels = <PageFilter, String>{
  PageFilter.original: 'Original',
  PageFilter.blackWhite: 'B&W',
  PageFilter.enhance: 'Magic color',
  PageFilter.vivid: 'Vivid',
  PageFilter.lighten: 'Lighten',
  PageFilter.grayscale: 'Grayscale',
};

/// Every filter with a small picture of what it does to [page]: in a row to
/// scroll through, or with [large] all of them at once.
class FilterPicker extends StatefulWidget {
  const FilterPicker({
    super.key,
    required this.page,
    required this.selected,
    required this.fullAccess,
    required this.onPick,
    this.large = false,
  });

  final ScanPage page;

  /// The filter that is on now. Null if it is not the same on every page.
  final PageFilter? selected;
  final bool fullAccess, large;
  final ValueChanged<PageFilter> onPick;

  @override
  State<FilterPicker> createState() => _FilterPickerState();
}

class _FilterPickerState extends State<FilterPicker> {
  /// Pictures of the last few pages, so swiping back shows them at once.
  final _made = <String, Map<PageFilter, Uint8List>>{};
  Timer? _timer;

  // Only the crop changes what the small pictures show.
  static String _key(ScanPage page) => '${page.id} ${page.edits.corners}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(FilterPicker old) {
    super.didUpdateWidget(old);
    if (_key(old.page) != _key(widget.page)) _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _load() {
    _timer?.cancel();
    final page = widget.page, key = _key(page);
    if (_made.containsKey(key)) return;
    // In the row, only when a swipe to another page is over.
    _timer = Timer(Duration(milliseconds: widget.large ? 0 : 300), () async {
      try {
        final previews = await context.read<DocumentsStore>().filterPreviews(page, side: widget.large ? 360 : 220);
        if (!mounted) return;
        setState(() {
          if (_made.length >= 8) _made.remove(_made.keys.first);
          _made[key] = previews;
        });
      } catch (_) {
        // The page itself stays as the picture.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.large) {
      return SizedBox(
        height: 112,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [for (final f in PageFilter.values) _filter(f, 66, 78)]),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LayoutBuilder(
        builder: (_, box) {
          final columns = box.maxWidth < 520 ? 3 : 6;
          final width = (box.maxWidth / columns).floorToDouble() - 8;
          return Wrap(children: [for (final f in PageFilter.values) _filter(f, width, width * 1.25)]);
        },
      ),
    );
  }

  Widget _filter(PageFilter filter, double width, double height) {
    final scheme = Theme.of(context).colorScheme, large = widget.large;
    final page = widget.page, on = widget.selected == filter;
    final picture = _made[_key(page)]?[filter];
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => widget.onPick(filter),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(
            children: [
              Stack(children: [
                Container(
                  width: width,
                  height: height,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: on
                          ? large ? scheme.primary : Brand.beam
                          : large ? scheme.outlineVariant : Colors.transparent,
                      width: on || !large ? 3 : 1,
                    ),
                  ),
                  child: RotatedBox(
                    quarterTurns: page.rotation ~/ 90,
                    child: picture != null
                        ? Image.memory(picture, fit: BoxFit.cover, gaplessPlayback: true)
                        : Image.file(
                            context.read<DocumentsStore>().storage.resolve(page.file),
                            cacheWidth: large ? 360 : 200,
                            fit: BoxFit.cover,
                            opacity: const AlwaysStoppedAnimation(0.4),
                            errorBuilder: (_, _, _) => const SizedBox(),
                          ),
                  ),
                ),
                if (!widget.fullAccess && !filter.isFree)
                  const Positioned(top: 7, right: 7, child: PremiumLock()),
              ]),
              SizedBox(height: large ? 6 : 4),
              SizedBox(
                width: large ? width : null,
                child: large
                    ? FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          filterLabels[filter]!,
                          style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
                        ),
                      )
                    : Text(filterLabels[filter]!, style: const TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
