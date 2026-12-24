import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/documents_store.dart';
import '../theme.dart';
import 'common.dart';
import 'page_actions.dart';

/// Every filter with a small picture of what it does to [page].
class FilterStrip extends StatefulWidget {
  const FilterStrip({super.key, required this.page, required this.fullAccess, required this.onPick});

  final ScanPage page;
  final bool fullAccess;
  final ValueChanged<PageFilter> onPick;

  @override
  State<FilterStrip> createState() => _FilterStripState();
}

class _FilterStripState extends State<FilterStrip> {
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
  void didUpdateWidget(FilterStrip old) {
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
    // Once the swipe is over, because making them keeps the phone busy.
    _timer = Timer(const Duration(milliseconds: 300), () async {
      try {
        final previews = await context.read<DocumentsStore>().filterPreviews(page);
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
    final page = widget.page;
    final previews = _made[_key(page)];
    final file = context.read<DocumentsStore>().storage.resolve(page.file);
    return SizedBox(
      height: 112,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            for (final f in PageFilter.values)
              Semantics(
                button: true,
                selected: page.edits.filter == f,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => widget.onPick(f),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: Column(
                      children: [
                        Stack(children: [
                          Container(
                            width: 66,
                            height: 78,
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: Colors.white10,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: page.edits.filter == f ? Brand.beam : Colors.transparent,
                                width: 3,
                              ),
                            ),
                            child: RotatedBox(
                              quarterTurns: page.rotation ~/ 90,
                              child: previews?[f] != null
                                  ? Image.memory(previews![f]!, fit: BoxFit.cover, gaplessPlayback: true)
                                  : Image.file(
                                      file,
                                      cacheWidth: 200,
                                      fit: BoxFit.cover,
                                      opacity: const AlwaysStoppedAnimation(0.4),
                                      errorBuilder: (_, _, _) => const SizedBox(),
                                    ),
                            ),
                          ),
                          if (!widget.fullAccess && !f.isFree)
                            const Positioned(top: 7, right: 7, child: PremiumLock()),
                        ]),
                        const SizedBox(height: 4),
                        Text(filterLabels[f]!, style: const TextStyle(fontSize: 11)),
                      ],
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
