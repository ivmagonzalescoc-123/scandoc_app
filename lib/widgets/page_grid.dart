import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/documents_store.dart';
import '../theme.dart';

/// Where a page lies in [area] when it is shown as large as possible.
Rect fitPage(ScanPage page, Rect area) {
  final turned = page.rotation % 180 != 0;
  final size = Size(
    (turned ? page.height : page.width).toDouble(),
    (turned ? page.width : page.height).toDouble(),
  );
  return Alignment.center.inscribe(applyBoxFit(BoxFit.contain, size, area.size).destination, area);
}

/// The places of the pages in a [PageGrid] of this width.
class PageGridLayout {
  PageGridLayout(this.width) : columns = math.max(3, width ~/ 140);

  static const gap = 12.0, side = 16.0, top = 8.0, label = 26.0;

  final double width;
  final int columns;

  late final double tileWidth = (width - side * 2 - gap * (columns - 1)) / columns;
  late final double tileHeight = tileWidth * 1.35;

  /// Where the picture of a page goes, before scrolling.
  Rect place(int index) => Rect.fromLTWH(
        side + index % columns * (tileWidth + gap),
        top + index ~/ columns * (tileHeight + label + gap),
        tileWidth,
        tileHeight,
      );

  /// How far to scroll to bring a page into the middle of [height].
  double offsetFor(int index, int count, double height) {
    final end = place(count - 1).bottom + label + side;
    return (place(index).center.dy - height / 2).clamp(0.0, math.max(0.0, end - height));
  }
}

/// All pages of a document, small.
class PageGrid extends StatelessWidget {
  const PageGrid({
    super.key,
    required this.pages,
    required this.layout,
    required this.controller,
    required this.current,
    required this.selected,
    required this.shown,
    required this.onTap,
    required this.onLongPress,
  });

  final List<ScanPage> pages;
  final PageGridLayout layout;
  final ScrollController controller;

  /// The page that was open, and is still flying to its place until [shown]
  /// reaches 1.
  final int current;
  final Animation<double> shown;

  /// The selected pages, or null while nothing is being selected.
  final Set<String>? selected;
  final ValueChanged<int> onTap, onLongPress;

  @override
  Widget build(BuildContext context) => GridView.builder(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(
          PageGridLayout.side,
          PageGridLayout.top,
          PageGridLayout.side,
          PageGridLayout.side,
        ),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: layout.columns,
          crossAxisSpacing: PageGridLayout.gap,
          mainAxisSpacing: PageGridLayout.gap,
          mainAxisExtent: layout.tileHeight + PageGridLayout.label,
        ),
        itemCount: pages.length,
        itemBuilder: _tile,
      );

  Widget _tile(BuildContext context, int i) {
    final page = pages[i];
    final on = selected?.contains(page.id);
    final picture = fitPage(page, Offset.zero & Size(layout.tileWidth, layout.tileHeight));
    final seen = (page.rotation % 180 == 0 ? picture.width : picture.height) * MediaQuery.devicePixelRatioOf(context);

    Widget tile = Stack(
      children: [
        Positioned.fromRect(
          rect: picture,
          child: RotatedBox(
            quarterTurns: page.rotation ~/ 90,
            child: Image(
              image: ResizeImage(
                FileImage(context.read<DocumentsStore>().storage.resolve(page.file)),
                width: math.max(1, math.min(page.width, seen.ceil())),
              ),
              fit: BoxFit.fill,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const ColoredBox(
                color: Colors.white10,
                child: Icon(Icons.broken_image_outlined, color: Colors.white54),
              ),
            ),
          ),
        ),
        if (on ?? false)
          Positioned.fromRect(
            rect: picture,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Brand.beam.withValues(alpha: 0.18),
                border: Border.all(color: Brand.beam, width: 3),
              ),
            ),
          ),
        if (on != null)
          Positioned(
            right: layout.tileWidth - picture.right + 4,
            top: picture.top + 4,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: on ? Brand.beam : Colors.black45,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: on ? const Icon(Icons.check, size: 16, color: Brand.navy) : null,
            ),
          ),
      ],
    );
    if (i == current) {
      tile = AnimatedBuilder(
        animation: shown,
        builder: (_, child) => Opacity(opacity: shown.value == 1 ? 1 : 0, child: child),
        child: tile,
      );
    }
    return Semantics(
      button: true,
      selected: on,
      label: 'Page ${i + 1}',
      excludeSemantics: true,
      onTap: () => onTap(i),
      onLongPress: () => onLongPress(i),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(i),
        onLongPress: () => onLongPress(i),
        child: Column(
          children: [
            SizedBox(width: layout.tileWidth, height: layout.tileHeight, child: tile),
            const SizedBox(height: 6),
            Text(
              '${i + 1}',
              style: TextStyle(
                height: 1.2,
                fontSize: 13,
                fontWeight: i == current && on == null ? FontWeight.w700 : FontWeight.w500,
                color: i == current && on == null ? Brand.beam : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
