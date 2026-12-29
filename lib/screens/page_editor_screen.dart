import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/marks.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/document_actions.dart';
import '../widgets/filter_picker.dart';
import '../widgets/glass.dart';
import '../widgets/page_actions.dart';
import '../widgets/page_compare.dart';
import '../widgets/page_grid.dart';
import '../widgets/tool_button.dart';
import 'crop_screen.dart';
import 'markup_screen.dart';

enum _Panel { filters, adjust }

/// A document's pages, one at a time and as large as the screen. Swipe for the
/// next one, zoom in to look closer, and zoom out to see all pages and select
/// several.
class PageEditorScreen extends StatefulWidget {
  const PageEditorScreen({super.key, required this.docId, this.pageId, this.select = false});

  final String docId;
  final String? pageId;

  /// Whether to start with all pages in view and [pageId] selected.
  final bool select;

  @override
  State<PageEditorScreen> createState() => _PageEditorScreenState();
}

class _PageEditorScreenState extends State<PageEditorScreen> with TickerProviderStateMixin {
  /// Room beside a page, so two pages don't touch during a swipe.
  static const _edge = 5.0;

  late final PageController _pager;
  late int _index;
  _Panel? _panel = _Panel.filters;
  bool _all = false;

  /// Whether the original is shown with the page. The tools stay in use.
  bool _comparing = false;

  /// Progress text while pages are being processed.
  String? _busy;

  /// While the scanner is open for more pages. Leaving now would lose them.
  bool _scanning = false;

  bool get _idle => _busy == null && !_scanning;

  // Slider positions while dragging.
  double? _brightness, _contrast, _sharpness;

  // Looking closer at one page.
  final _zoom = TransformationController();
  bool _zoomed = false;
  Offset _tapped = Offset.zero;
  late final _zooming = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  Animation<Matrix4>? _zoomPath;

  /// From one page (0) to all of them (1). Follows the fingers during a pinch.
  late final _out = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
  bool _overview = false;

  /// Whether going back from all pages leaves this screen.
  bool _startedWide = false;

  /// Made when the grid opens, scrolled to the page that is open by then.
  ScrollController? _grid;
  Size _body = Size.zero;

  // Fingers on the page. With two, the page must not swipe away.
  int _fingers = 0;
  bool _pinched = false;

  bool _selecting = false;
  final _selected = <String>{};

  DocumentsStore get _store => context.read<DocumentsStore>();
  ScanDocument? get _doc => _store.byId(widget.docId);

  @override
  void initState() {
    super.initState();
    final pages = _doc?.pages ?? const [];
    final at = pages.indexWhere((p) => p.id == widget.pageId);
    _index = at < 0 ? 0 : at;
    _pager = PageController(initialPage: _index);
    if (widget.select || pages.isEmpty) {
      _overview = _startedWide = true;
      _out.value = 1;
      _selecting = widget.select && at >= 0;
      if (_selecting) _selected.add(widget.pageId!);
    }
    _zoom.addListener(() {
      final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
    });
    _zooming.addListener(() => _zoom.value = _zoomPath!.value);
    _out.addStatusListener((status) {
      if (status != AnimationStatus.dismissed) return;
      final old = _grid;
      _grid = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
    });
  }

  @override
  void dispose() {
    _pager.dispose();
    _zooming.dispose();
    _zoom.dispose();
    _out.dispose();
    _grid?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- Changes

  List<String> _targets(ScanDocument doc, ScanPage page) => _all ? [for (final p in doc.pages) p.id] : [page.id];

  Future<void> _work(int total, Future<void> Function(void Function(int done) progress) task) async {
    if (_busy != null) return;
    String label(int done) => total == 1 ? 'Working…' : 'Page ${done < total ? done + 1 : total} of $total…';
    setState(() => _busy = label(0));
    try {
      await task((done) {
        if (mounted) setState(() => _busy = label(done));
      });
    } catch (e) {
      if (mounted) showMessage(context, 'Could not change the page', '$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _brightness = _contrast = _sharpness = null;
        });
      }
    }
  }

  void _edit(ScanDocument doc, ScanPage page, PageEdits Function(ScanPage p) change) {
    final ids = _targets(doc, page);
    _work(ids.length, (progress) => _store.editPages(doc.id, ids, change, onProgress: progress));
  }

  /// Scans more pages into this document, and opens the first of them.
  Future<void> _scanMore(ScanDocument doc) async {
    if (!_idle) return;
    setState(() => _scanning = true);
    final added = await scanMore(context, doc);
    if (!mounted) return;
    setState(() => _scanning = false);
    if (added == 0) return;
    // The pager only gets the new pages with the next frame.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await _jumpTo(math.max(0, (_doc?.pages.length ?? 0) - added));
  }

  /// Shows a page at once. After pages were added, the pager only finds out how
  /// far it can go when it moves. Until then it springs back, and reports the
  /// page that used to be the last one.
  Future<void> _jumpTo(int index) async {
    if (!_pager.hasClients) return;
    _pager.jumpToPage(index);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_pager.hasClients) return;
    _pager.jumpToPage(index);
    if (_index != index) setState(() => _index = index);
  }

  Future<void> _download(ScanDocument doc, ScanPage page) async {
    if (doc.pages.length == 1) return downloadImages(context, doc);
    final all = await showGlassSheet<bool>(
      context,
      title: 'Download as pictures',
      builder: (sheet) => [
        ListTile(
          leading: const Icon(Icons.image_outlined),
          title: const Text('This page'),
          onTap: () => Navigator.pop(sheet, false),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: Text('All ${doc.pages.length} pages'),
          onTap: () => Navigator.pop(sheet, true),
        ),
      ],
    );
    if (all != null && mounted) await downloadImages(context, doc, all ? null : [page]);
  }

  /// Opens the page to draw on, to sign or to put an image on. With "Apply to
  /// all", what was added goes to the same place on every page.
  Future<void> _markup(ScanDocument doc, ScanPage page, MarkupStart start) async {
    if (!await unlockMarkup(context, doc) || !mounted) return;
    final ids = _targets(doc, page);
    final marks = await Navigator.of(context).push(
      MaterialPageRoute<List<Mark>>(
        fullscreenDialog: true,
        builder: (_) => MarkupScreen(page: page, start: start, pageCount: ids.length),
      ),
    );
    if (marks == null || !mounted) return;
    final added = [for (final m in marks) if (!page.edits.marks.contains(m)) m];
    await _work(
      ids.length,
      (progress) => _store.editPages(
        doc.id,
        ids,
        (p) => p.edits.withMarks(
          p.id == page.id
              ? marks
              : [...p.edits.marks, for (final m in added) turnMark(m, (page.rotation - p.rotation) ~/ 90)],
        ),
        onProgress: progress,
      ),
    );
  }

  Future<void> _crop(ScanDocument doc, ScanPage page) async {
    if (!_all || doc.pages.length == 1) {
      if (page.edits.marks.isNotEmpty) {
        final ok = await confirm(
          context,
          title: 'Crop this page again?',
          body: 'Drawings, text and signatures on it will be removed.',
          action: 'Crop',
          destructive: true,
        );
        if (!ok || !mounted) return;
      }
      final result = await Navigator.of(context).push(
        MaterialPageRoute<CropResult>(fullscreenDialog: true, builder: (_) => CropScreen(page: page)),
      );
      if (result == null || !mounted) return;
      await _work(
        1,
        (_) => _store.editPages(doc.id, [page.id], (p) => p.edits.withCorners(result.corners)),
      );
      return;
    }
    final ok = await confirm(
      context,
      title: 'Auto-crop all pages?',
      body: 'ScanDoc finds the paper on every page and crops to it. Pages where it isn’t clear stay as they are.',
      action: 'Auto-crop',
    );
    if (!ok || !mounted) return;
    final total = doc.pages.length;
    await _work(total, (progress) async {
      final found = await _store.autoCrop(doc.id, _targets(doc, page), onProgress: progress);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cropped $found of $total pages')));
    });
  }

  Future<void> _delete(ScanDocument doc, ScanPage page) async {
    final ok = await confirm(context, title: 'Delete this page?', action: 'Delete', destructive: true);
    if (!ok || !mounted) return;
    if (doc.pages.length == 1) Navigator.of(context).pop();
    await _store.removePages(doc.id, {page.id});
  }

  Future<void> _deleteSelected(ScanDocument doc, Set<String> ids) async {
    await deletePages(context, doc, ids);
    if (mounted && !(_doc?.pages.any((p) => ids.contains(p.id)) ?? false)) _stopSelecting();
  }

  // ------------------------------------------------- Zooming in and out

  void _toggleZoom() {
    // Around the place that was tapped.
    final target = _zoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
          ..translateByDouble(-_tapped.dx * 1.5, -_tapped.dy * 1.5, 0, 1)
          ..scaleByDouble(2.5, 2.5, 1, 1));
    _zoomPath = Matrix4Tween(begin: _zoom.value, end: target)
        .animate(CurvedAnimation(parent: _zooming, curve: Curves.easeOutCubic));
    _zooming.forward(from: 0);
  }

  void _touch(int change) {
    final before = _fingers > 1;
    _fingers = math.max(0, _fingers + change);
    if (_fingers > 1) _pinched = true;
    if (before != _fingers > 1) setState(() {});
    if (_fingers > 0 || !_pinched) return;
    _pinched = false;
    // The first finger may have moved the page aside before the second came.
    final page = _pager.hasClients ? _pager.page ?? 0 : 0;
    if (page != page.roundToDouble()) {
      _pager.animateToPage(page.round(), duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
  }

  void _pinch(ScaleUpdateDetails d) {
    if (_zoomed || _overview || _busy != null || d.pointerCount < 2) return;
    _out.value = ((1 - d.scale) * 1.6).clamp(0.0, 0.95);
  }

  void _endPinch(ScaleEndDetails _) {
    if (_overview || _out.value == 0) return;
    _out.value > 0.25 ? _showAll() : _out.animateBack(0, curve: Curves.easeOutCubic);
  }

  void _showAll() {
    _zoom.value = Matrix4.identity();
    setState(() {
      _overview = true;
      _comparing = false;
    });
    _out.animateTo(1, curve: Curves.easeInOutCubic);
  }

  /// Zooms in on one page from all of them.
  Future<void> _showPage(ScanDocument doc, int index) async {
    if (!_overview) return;
    setState(() {
      _index = index;
      _startedWide = false;
      _selecting = false;
      _selected.clear();
    });
    _jumpTo(index);
    // Have the large picture ready, but don't make anyone wait for it.
    await Future.any([
      precacheImage(_picture(doc.pages[index]), context, onError: (_, _) {}),
      Future<void>.delayed(const Duration(milliseconds: 150)),
    ]);
    if (!mounted || !_overview) return;
    setState(() => _overview = false);
    _out.animateBack(0, curve: Curves.easeInOutCubic);
  }

  void _toggle(ScanPage page) => setState(() {
        _selecting = true;
        if (!_selected.remove(page.id)) _selected.add(page.id);
      });

  void _stopSelecting() => setState(() {
        _selecting = false;
        _selected.clear();
      });

  void _back() {
    if (_selecting) return _stopSelecting();
    if (_comparing) return setState(() => _comparing = false);
    final doc = _doc;
    if (_overview && doc != null && doc.pages.isNotEmpty) {
      _showPage(doc, _index.clamp(0, doc.pages.length - 1));
    }
  }

  /// The picture of a page, as sharp as the screen can show. [sharp] is for
  /// zooming in; huge scans are never decoded in full.
  ImageProvider _picture(ScanPage page, {bool sharp = false}) {
    final screen = MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context);
    final width = page.rotation % 180 == 0 ? screen : screen * page.width / math.max(1, page.height);
    return ResizeImage(
      FileImage(_store.storage.resolve(page.file)),
      width: math.max(1, math.min(page.width, sharp ? 2600 : math.min(2000, width.ceil()))),
    );
  }

  // ----------------------------------------------------------------- Screen

  @override
  Widget build(BuildContext context) {
    final doc = context.watch<DocumentsStore>().byId(widget.docId);
    if (doc == null) {
      return AppScaffold(appBar: AppBar(), body: const Center(child: Text('This document no longer exists.')));
    }
    final pages = doc.pages;
    final index = pages.isEmpty ? 0 : _index.clamp(0, pages.length - 1);
    final fullAccess = context.watch<MembershipStore>().hasFullAccess;
    // Derived from current pages, so deleted and cut pages drop out on their own.
    final selected = {for (final p in pages) if (_selected.contains(p.id)) p.id};

    return PopScope(
      canPop: _idle && !_selecting && !_comparing && (!_overview || _startedWide || pages.isEmpty),
      onPopInvokedWithResult: (popped, _) => popped || !_idle ? null : _back(),
      child: Theme(
        data: darkTheme,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: _overview ? _allBar(doc, selected) : _pageBar(doc, index),
          body: LayoutBuilder(
            builder: (_, box) {
              _body = box.biggest;
              final layout = PageGridLayout(box.maxWidth);
              // Only built once it shows.
              final all = IgnorePointer(
                ignoring: !_overview,
                child: Builder(builder: (_) => _allPages(doc, index, layout, selected, fullAccess)),
              );
              final page = pages.isEmpty ? null : _onePage(doc, index, layout, fullAccess);
              return AnimatedBuilder(
                animation: _out,
                builder: (_, _) => Stack(
                  children: [
                    if (_out.value > 0)
                      Positioned.fill(key: const ValueKey('all'), child: Opacity(opacity: _out.value, child: all)),
                    if (page != null)
                      Positioned.fill(
                        key: const ValueKey('one'),
                        child: Offstage(offstage: _out.value == 1, child: IgnorePointer(ignoring: _overview, child: page)),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  AppBar _pageBar(ScanDocument doc, int index) => AppBar(
        backgroundColor: Colors.black,
        title: Text('Page ${index + 1} of ${doc.pages.length}'),
        actions: [
          IconButton(
            onPressed: _idle ? _showAll : null,
            icon: const Icon(Icons.grid_view_rounded),
            tooltip: 'All pages',
          ),
          IconButton(
            onPressed: _idle ? () => _download(doc, doc.pages[index]) : null,
            icon: const Icon(Icons.download_outlined),
            tooltip: 'Download as picture',
          ),
          TextButton(
            onPressed: _idle ? () => Navigator.of(context).pop() : null,
            child: const Text('Done'),
          ),
        ],
      );

  AppBar _allBar(ScanDocument doc, Set<String> selected) {
    final every = selected.length == doc.pages.length;
    return AppBar(
      backgroundColor: Colors.black,
      leading: _selecting
          ? IconButton(onPressed: _stopSelecting, icon: const Icon(Icons.close), tooltip: 'Stop selecting')
          : null,
      title: Text(_selecting ? '${selected.length} selected' : countPages(doc.pages.length)),
      actions: [
        if (_selecting)
          TextButton(
            onPressed: () => setState(() {
              _selected.clear();
              if (!every) _selected.addAll(doc.pages.map((p) => p.id));
            }),
            child: Text(every ? 'Unselect all' : 'Select all'),
          )
        else ...[
          if (doc.pages.isNotEmpty)
            TextButton(onPressed: () => setState(() => _selecting = true), child: const Text('Select')),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        ],
      ],
    );
  }

  Widget _allPages(ScanDocument doc, int index, PageGridLayout layout, Set<String> selected, bool fullAccess) {
    final pages = doc.pages;
    if (pages.isNotEmpty) {
      _grid ??= ScrollController(initialScrollOffset: layout.offsetFor(index, pages.length, _body.height - 130));
    }
    final some = selected.isNotEmpty;
    VoidCallback? premium(String feature, VoidCallback action) =>
        some ? () => requirePremium(context, feature, action) : null;
    return Column(
      children: [
        Expanded(
          child: pages.isEmpty
              ? const Center(child: Text('There are no pages here.', style: TextStyle(color: Colors.white70)))
              : PageGrid(
                  pages: pages,
                  layout: layout,
                  controller: _grid!,
                  current: index,
                  shown: _out,
                  selected: _selecting ? selected : null,
                  onTap: (i) => _selecting ? _toggle(pages[i]) : _showPage(doc, i),
                  onLongPress: (i) {
                    HapticFeedback.selectionClick();
                    _toggle(pages[i]);
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: _selecting
              ? Row(
                  children: [
                    ToolButton(Icons.auto_fix_high, 'Filter', some ? () => filterPages(context, doc, selected) : null),
                    ToolButton(Icons.rotate_right, 'Rotate', some ? () => _store.rotatePages(doc.id, selected) : null),
                    ToolButton(
                      Icons.chevron_left,
                      'Earlier',
                      premium('Moving pages', () => _store.movePages(doc.id, selected, -1)),
                      locked: !fullAccess,
                    ),
                    ToolButton(
                      Icons.chevron_right,
                      'Later',
                      premium('Moving pages', () => _store.movePages(doc.id, selected, 1)),
                      locked: !fullAccess,
                    ),
                    ToolButton(
                      Icons.content_cut,
                      'Cut',
                      premium('Cutting pages', () => cutPages(context, doc, selected)),
                      locked: !fullAccess,
                    ),
                    ToolButton(
                      Icons.delete_outline,
                      'Delete',
                      some ? () => _deleteSelected(doc, selected) : null,
                      danger: true,
                    ),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (pages.isNotEmpty)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 10),
                          child: Text(
                            'Tap a page to open it. Hold one to select several.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, color: Colors.white70),
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: () => addPages(context, doc),
                        icon: const Icon(Icons.add),
                        label: const Text('Add pages'),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _onePage(ScanDocument doc, int index, PageGridLayout layout, bool fullAccess) {
    final page = doc.pages[index];
    final pager = Listener(
      onPointerDown: (_) => _touch(1),
      onPointerUp: (_) => _touch(-1),
      onPointerCancel: (_) => _touch(-1),
      child: PageView.builder(
        controller: _pager,
        // Keeps the pages on both sides ready, so a swipe never waits.
        allowImplicitScrolling: true,
        physics: _zoomed || _busy != null || _fingers > 1 ? const NeverScrollableScrollPhysics() : null,
        itemCount: doc.pages.length,
        onPageChanged: (i) => setState(() {
          _index = i;
          _brightness = _contrast = _sharpness = null;
          _zoom.value = Matrix4.identity();
        }),
        itemBuilder: (_, i) => _pageView(doc.pages[i], i == index),
      ),
    );
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (_, box) {
              final from = fitPage(page, Rect.fromLTRB(_edge, 0, box.maxWidth - _edge, box.maxHeight));
              return Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedBuilder(
                    animation: _out,
                    child: pager,
                    builder: (_, child) {
                      // Flies between the whole screen and its place in the grid.
                      final grid = _grid;
                      final scrolled = grid != null && grid.hasClients ? grid.offset : grid?.initialScrollOffset ?? 0;
                      final to = fitPage(page, layout.place(index).translate(0, -scrolled));
                      final at = Rect.lerp(from, to, _out.value)!;
                      final scale = at.width / from.width;
                      return Transform(
                        transform: Matrix4.identity()
                          ..translateByDouble(at.left - from.left * scale, at.top - from.top * scale, 0, 1)
                          ..scaleByDouble(scale, scale, 1, 1),
                        child: child,
                      );
                    },
                  ),
                  if (_comparing)
                    PageCompare(page: page, onClose: () => setState(() => _comparing = false))
                  else
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 10,
                      child: FadeTransition(
                        opacity: ReverseAnimation(CurveTween(curve: const Interval(0, 0.5)).animate(_out)),
                        // Below each other if large letters leave no room.
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          runSpacing: 8,
                          children: [
                            _overPage(
                              Icons.document_scanner_outlined,
                              'Scan more',
                              _idle ? () => _scanMore(doc) : null,
                              main: true,
                            ),
                            if (!page.edits.isNone && _busy == null)
                              _overPage(Icons.compare, 'Compare', () => setState(() => _comparing = true)),
                          ],
                        ),
                      ),
                    ),
                  if (_busy != null)
                    ColoredBox(
                      color: Colors.black54,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text(_busy!, style: const TextStyle(color: Colors.white)),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        FadeTransition(
          opacity: ReverseAnimation(CurveTween(curve: const Interval(0, 0.5)).animate(_out)),
          child: AbsorbPointer(
            absorbing: !_idle,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (doc.pages.length > 1)
                    SwitchListTile(
                      dense: true,
                      title: Text('Apply to all ${doc.pages.length} pages'),
                      value: _all,
                      onChanged: (v) => setState(() => _all = v),
                    ),
                  if (_panel == _Panel.filters)
                    FilterPicker(
                      page: page,
                      selected: page.edits.filter,
                      onPick: (f) => _edit(doc, page, (p) => p.edits.withFilter(f)),
                    ),
                  if (_panel == _Panel.adjust) _adjust(doc, page),
                  _tools(doc, page, fullAccess),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// A button on top of the page, readable on white paper and on dark photos.
  Widget _overPage(IconData icon, String label, VoidCallback? onTap, {bool main = false}) =>
      FilledButton.icon(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: main ? null : Colors.black.withValues(alpha: 0.75),
          foregroundColor: main ? null : Colors.white,
          disabledBackgroundColor: Colors.black.withValues(alpha: 0.75),
          disabledForegroundColor: Colors.white54,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          side: main ? null : const BorderSide(color: Colors.white38),
        ),
        icon: Icon(icon, size: 20),
        label: Text(label),
      );

  Widget _pageView(ScanPage page, bool current) => GestureDetector(
        key: ValueKey(page.id),
        onDoubleTapDown: (d) => _tapped = d.localPosition,
        onDoubleTap: current ? _toggleZoom : null,
        child: InteractiveViewer(
          transformationController: current ? _zoom : null,
          panEnabled: current && _zoomed,
          minScale: 1,
          maxScale: 6,
          onInteractionUpdate: _pinch,
          onInteractionEnd: _endPinch,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _edge),
            child: RotatedBox(
              quarterTurns: page.rotation ~/ 90,
              child: Image(
                image: _picture(page, sharp: current && _zoomed),
                fit: BoxFit.contain,
                gaplessPlayback: true,
                // Small pictures fill the screen as well.
                width: double.infinity,
                height: double.infinity,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
              ),
            ),
          ),
        ),
      );

  Widget _adjust(ScanDocument doc, ScanPage page) {
    final brightness = _brightness ?? page.edits.brightness.toDouble();
    final contrast = _contrast ?? page.edits.contrast.toDouble();
    final sharpness = _sharpness ?? page.edits.sharpness.toDouble();
    void apply(double _) =>
        _edit(doc, page, (p) => p.edits.withLight(brightness.round(), contrast.round(), sharpness.round()));
    Widget row(IconData icon, String label, double value, ValueChanged<double> onChanged, {double min = -100}) => Row(
          children: [
            const SizedBox(width: 16),
            Icon(icon, size: 20),
            const SizedBox(width: 8),
            SizedBox(width: 72, child: Text(label, style: const TextStyle(fontSize: 13))),
            Expanded(
              child: Slider(
                min: min,
                max: 100,
                value: value,
                label: label,
                onChanged: onChanged,
                onChangeEnd: apply,
              ),
            ),
            SizedBox(width: 40, child: Text('${value.round()}', style: const TextStyle(fontSize: 13))),
          ],
        );
    return SizedBox(
      height: 148,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          row(Icons.brightness_6, 'Brightness', brightness, (v) => setState(() => _brightness = v)),
          row(Icons.contrast, 'Contrast', contrast, (v) => setState(() => _contrast = v)),
          row(Icons.deblur, 'Sharpness', sharpness, (v) => setState(() => _sharpness = v), min: 0),
        ],
      ),
    );
  }

  Widget _tools(ScanDocument doc, ScanPage page, bool fullAccess) {
    void show(_Panel panel) => setState(() => _panel = _panel == panel ? null : panel);
    final canMark = fullAccess || doc.markupUnlocked;
    return Row(
      children: [
        ToolButton(
          Icons.auto_fix_high,
          'Filters',
          () => show(_Panel.filters),
          active: _panel == _Panel.filters,
        ),
        ToolButton(
          Icons.tune,
          'Adjust',
          () => requirePremium(context, 'Adjusting light', () => show(_Panel.adjust)),
          active: _panel == _Panel.adjust,
          locked: !fullAccess,
        ),
        ToolButton(Icons.crop, 'Crop', () => _crop(doc, page)),
        ToolButton(
          Icons.rotate_right,
          'Rotate',
          () => _store.rotatePages(doc.id, _targets(doc, page).toSet()),
        ),
        ToolButton(Icons.edit_outlined, 'Draw', () => _markup(doc, page, MarkupStart.draw), locked: !canMark),
        ToolButton(Icons.draw_outlined, 'Sign', () => _markup(doc, page, MarkupStart.sign), locked: !canMark),
        ToolButton(
          Icons.add_photo_alternate_outlined,
          'Image',
          () => requirePremium(context, 'Attaching images', () => _markup(doc, page, MarkupStart.image)),
          locked: !fullAccess,
        ),
        ToolButton(Icons.delete_outline, 'Delete', () => _delete(doc, page)),
      ],
    );
  }
}
