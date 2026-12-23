import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/documents_store.dart';
import '../widgets/common.dart';
import 'crop_screen.dart';

const filterLabels = <PageFilter, String>{
  PageFilter.original: 'Original',
  PageFilter.enhance: 'Enhance',
  PageFilter.vivid: 'Vivid',
  PageFilter.lighten: 'Lighten',
  PageFilter.grayscale: 'Grayscale',
  PageFilter.blackWhite: 'B&W',
};

enum _Panel { filters, adjust }

/// Full-screen view of a document's pages. Swipe between pages, pinch to zoom,
/// and change one page or all of them.
class PageEditorScreen extends StatefulWidget {
  const PageEditorScreen({super.key, required this.docId, this.pageId});

  final String docId;
  final String? pageId;

  @override
  State<PageEditorScreen> createState() => _PageEditorScreenState();
}

class _PageEditorScreenState extends State<PageEditorScreen> {
  late final PageController _pager;
  late int _index;
  final _zoom = TransformationController();
  bool _zoomed = false;
  _Panel? _panel = _Panel.filters;
  bool _all = false;

  /// Progress text while pages are being processed.
  String? _busy;

  // Slider positions while dragging.
  double? _brightness, _contrast;

  String? _previewKey;
  Future<Map<PageFilter, Uint8List>>? _previews;

  DocumentsStore get _store => context.read<DocumentsStore>();

  @override
  void initState() {
    super.initState();
    final pages = _store.byId(widget.docId)?.pages ?? const [];
    final at = pages.indexWhere((p) => p.id == widget.pageId);
    _index = at < 0 ? 0 : at;
    _pager = PageController(initialPage: _index);
    _zoom.addListener(() {
      final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
    });
  }

  @override
  void dispose() {
    _pager.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _guard(VoidCallback action) => requirePremium(context, 'Editing pages', action);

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
          _brightness = _contrast = null;
        });
      }
    }
  }

  void _edit(ScanDocument doc, ScanPage page, PageEdits Function(ScanPage p) change) => _guard(() {
        final ids = _targets(doc, page);
        _work(ids.length, (progress) => _store.editPages(doc.id, ids, change, onProgress: progress));
      });

  void _rotate(ScanDocument doc, ScanPage page, int degrees) =>
      _guard(() => _store.rotatePages(doc.id, _targets(doc, page).toSet(), degrees: degrees));

  void _crop(ScanDocument doc, ScanPage page) => _guard(() async {
        if (!_all || doc.pages.length == 1) {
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
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('Cropped $found of $total pages')));
        });
      });

  void _delete(ScanDocument doc, ScanPage page) => _guard(() async {
        final ok = await confirm(
          context,
          title: 'Delete this page?',
          action: 'Delete',
          destructive: true,
        );
        if (!ok || !mounted) return;
        if (doc.pages.length == 1) Navigator.of(context).pop();
        await _store.removePages(doc.id, {page.id});
      });

  Future<Map<PageFilter, Uint8List>> _previewsFor(ScanPage page) {
    // Only the crop changes what the small previews show.
    final key = '${page.id} ${page.edits.corners}';
    if (key != _previewKey) {
      _previewKey = key;
      _previews = _store.filterPreviews(page);
    }
    return _previews!;
  }

  void _toggleZoom() =>
      _zoom.value = _zoomed ? Matrix4.identity() : (Matrix4.identity()..scaleByDouble(2.5, 2.5, 1, 1));

  @override
  Widget build(BuildContext context) {
    final doc = context.watch<DocumentsStore>().byId(widget.docId);
    if (doc == null || doc.pages.isEmpty) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('There are no pages here.')));
    }
    final index = _index.clamp(0, doc.pages.length - 1);
    final page = doc.pages[index];
    final many = doc.pages.length > 1;

    return Theme(
      data: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2563EB), brightness: Brightness.dark),
        useMaterial3: true,
      ),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            title: Text('Page ${index + 1} of ${doc.pages.length}'),
            actions: [
              TextButton(
                onPressed: _busy == null ? () => Navigator.of(context).pop() : null,
                child: const Text('Done'),
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    PageView.builder(
                      controller: _pager,
                      physics: _zoomed || _busy != null ? const NeverScrollableScrollPhysics() : null,
                      itemCount: doc.pages.length,
                      onPageChanged: (i) => setState(() {
                        _index = i;
                        _brightness = _contrast = null;
                        _zoom.value = Matrix4.identity();
                      }),
                      itemBuilder: (_, i) => _pageView(doc.pages[i], i == index),
                    ),
                    if (_busy != null)
                      Positioned.fill(
                        child: ColoredBox(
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
                      ),
                  ],
                ),
              ),
              AbsorbPointer(
                absorbing: _busy != null,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (many)
                        SwitchListTile(
                          dense: true,
                          title: Text('Apply to all ${doc.pages.length} pages'),
                          value: _all,
                          onChanged: (v) => setState(() => _all = v),
                        ),
                      if (_panel == _Panel.filters) _filters(doc, page),
                      if (_panel == _Panel.adjust) _adjust(doc, page),
                      _tools(doc, page),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pageView(ScanPage page, bool current) {
    final image = Center(
      child: RotatedBox(
        quarterTurns: page.rotation ~/ 90,
        child: Image.file(
          _store.storage.resolve(page.file),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          // Sharp enough to zoom in, without decoding huge images in full.
          cacheWidth: page.width > 2000 ? 2000 : null,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
        ),
      ),
    );
    if (!current) return image;
    return GestureDetector(
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _zoom,
        panEnabled: _zoomed,
        maxScale: 6,
        child: image,
      ),
    );
  }

  Widget _filters(ScanDocument doc, ScanPage page) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF2563EB), brightness: Brightness.dark);
    return SizedBox(
      height: 112,
      child: FutureBuilder<Map<PageFilter, Uint8List>>(
        future: _previewsFor(page),
        builder: (_, snapshot) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            for (final f in PageFilter.values)
              Semantics(
                button: true,
                selected: page.edits.filter == f,
                child: InkWell(
                  onTap: () => _edit(doc, page, (p) => p.edits.withFilter(f)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: Column(
                      children: [
                        Container(
                          width: 66,
                          height: 78,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: Colors.white10,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: page.edits.filter == f ? scheme.primary : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          child: snapshot.data?[f] == null
                              ? null
                              : RotatedBox(
                                  quarterTurns: page.rotation ~/ 90,
                                  child: Image.memory(snapshot.data![f]!, fit: BoxFit.cover, gaplessPlayback: true),
                                ),
                        ),
                        const SizedBox(height: 4),
                        Text(filterLabels[f]!, style: const TextStyle(fontSize: 11)),
                      ],
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _adjust(ScanDocument doc, ScanPage page) {
    final brightness = _brightness ?? page.edits.brightness.toDouble();
    final contrast = _contrast ?? page.edits.contrast.toDouble();
    void apply(double _) =>
        _edit(doc, page, (p) => p.edits.withLight(brightness.round(), contrast.round()));
    Widget row(IconData icon, String label, double value, ValueChanged<double> onChanged) => Row(
          children: [
            const SizedBox(width: 16),
            Icon(icon, size: 20),
            const SizedBox(width: 8),
            SizedBox(width: 72, child: Text(label, style: const TextStyle(fontSize: 13))),
            Expanded(
              child: Slider(
                min: -100,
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
      height: 112,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          row(Icons.brightness_6, 'Brightness', brightness, (v) => setState(() => _brightness = v)),
          row(Icons.contrast, 'Contrast', contrast, (v) => setState(() => _contrast = v)),
        ],
      ),
    );
  }

  Widget _tools(ScanDocument doc, ScanPage page) {
    void show(_Panel panel) => setState(() => _panel = _panel == panel ? null : panel);
    return Row(
      children: [
        for (final (icon, label, active, action) in [
          (Icons.auto_fix_high, 'Filters', _panel == _Panel.filters, () => show(_Panel.filters)),
          (Icons.tune, 'Adjust', _panel == _Panel.adjust, () => show(_Panel.adjust)),
          (Icons.crop, 'Crop', false, () => _crop(doc, page)),
          (Icons.rotate_left, 'Left', false, () => _rotate(doc, page, 270)),
          (Icons.rotate_right, 'Right', false, () => _rotate(doc, page, 90)),
          (Icons.delete_outline, 'Delete', false, () => _delete(doc, page)),
        ])
          Expanded(
            child: InkWell(
              onTap: action,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: active ? const Color(0xFF93B4FF) : Colors.white),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: TextStyle(fontSize: 11, color: active ? const Color(0xFF93B4FF) : Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
