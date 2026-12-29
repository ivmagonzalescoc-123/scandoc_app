import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import '../models.dart';
import '../state/id_photo_store.dart' show KeptIdPhoto;
import 'image_ops.dart' show Pixels;
import 'storage.dart';

/// A picture to put on a page, and its [width] as a part of the longest side of
/// an A4 page.
typedef Attachment = ({Uint8List picture, double width});

/// A page with scanned ID cards. [small] is that page, and [cards] where they are
/// on it, from 0 to 1.
class CardPage {
  CardPage(this.file, this.small, this.cards);

  final File file;
  final ui.Image small;
  final List<ui.Rect> cards;
}

/// The ID cards that were scanned here, the newest first. Those in documents with
/// a password stay out: they shouldn't be seen without it.
Future<List<CardPage>> scannedCards(List<ScanDocument> documents, Storage storage) async {
  const most = 8;
  final result = <CardPage>[];
  for (final doc in documents) {
    if (!doc.isCard || doc.lock != null) continue;
    for (final page in doc.pages) {
      if (result.length == most) return result;
      try {
        final file = storage.resolve(page.file);
        final small = await openImage(await file.readAsBytes(), longest: 1000);
        final cards = await _findCards((
          rgba: (await small.toByteData())!,
          width: small.width,
          height: small.height,
        ));
        cards.isEmpty ? small.dispose() : result.add(CardPage(file, small, cards));
      } catch (_) {
        // The others can still be used.
      }
    }
  }
  return result;
}

// On its own, so that nothing else is copied to the isolate.
Future<List<ui.Rect>> _findCards(Pixels page) => Isolate.run(() => findCards(page));

/// Where the cards are on a white page, from 0 to 1. A page has them below each
/// other, with white in between.
List<ui.Rect> findCards(Pixels page) {
  final (rgba: rgba, width: width, height: height) = page;
  bool used(int x, int y) {
    final p = (y * width + x) * 4;
    return math.min(rgba.getUint8(p), math.min(rgba.getUint8(p + 1), rgba.getUint8(p + 2))) < 243;
  }

  bool enough(int count, int of) => count > math.max(2, of * 0.012);

  final parts = <(int, int)>[];
  for (var y = 0; y < height; y++) {
    var count = 0;
    for (var x = 0; x < width; x++) {
      if (used(x, y)) count++;
    }
    if (!enough(count, width)) continue;
    // White parts of a card, like the paper around a photo, are lower than the
    // room between two cards.
    if (parts.isNotEmpty && y - parts.last.$2 < height * 0.03) {
      parts.last = (parts.last.$1, y);
    } else {
      parts.add((y, y));
    }
  }
  final cards = <ui.Rect>[];
  for (final (top, bottom) in parts) {
    if (bottom - top < height * 0.05) continue;
    var left = width, right = 0;
    for (var x = 0; x < width; x++) {
      var count = 0;
      for (var y = top; y <= bottom; y++) {
        if (used(x, y)) count++;
      }
      if (!enough(count, bottom - top)) continue;
      left = math.min(left, x);
      right = x;
    }
    if (right - left < width * 0.05) continue;
    cards.add(ui.Rect.fromLTRB(left / width, top / height, (right + 1) / width, (bottom + 1) / height));
  }
  return cards;
}

/// Cuts one card out of its page, at the size it has there.
Future<Attachment> cutCard(CardPage page, ui.Rect card) async {
  final whole = await openImage(await page.file.readAsBytes(), longest: 3400);
  final from = ui.Rect.fromLTRB(
    card.left * whole.width,
    card.top * whole.height,
    card.right * whole.width,
    card.bottom * whole.height,
  );
  final picture = await _picture(whole, from, longest: 1000);
  final width = from.width / math.max(whole.width, whole.height);
  whole.dispose();
  return (picture: picture, width: width);
}

/// Any photo or picture from the phone.
Future<Attachment> attachPhoto(Uint8List photo) async {
  final whole = await openImage(photo, longest: 1800);
  final from = ui.Offset.zero & ui.Size(whole.width.toDouble(), whole.height.toDouble());
  final picture = await _picture(whole, from, longest: 900);
  whole.dispose();
  return (picture: picture, width: 0.3);
}

/// An ID photo that was made here, in its real size.
Future<Attachment> attachIdPhoto(KeptIdPhoto photo) async {
  const a4 = 841.89;
  return (picture: await photo.file.readAsBytes(), width: photo.width / a4);
}

/// Small, because it is kept in the list of documents. A logo or stamp without a
/// background stays like that.
Future<Uint8List> _picture(ui.Image whole, ui.Rect from, {required int longest}) async {
  final scale = math.min(1.0, longest / from.longestSide);
  final width = math.max(1, (from.width * scale).round()), height = math.max(1, (from.height * scale).round());
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    whole,
    from,
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final drawn = recorder.endRecording();
  final small = await drawn.toImage(width, height);
  drawn.dispose();
  final pixels = (await small.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
  small.dispose();
  return _encode(pixels, width, height);
}

// On its own, so that nothing else is copied to the isolate.
Future<Uint8List> _encode(ByteData rgba, int width, int height) => Isolate.run(() {
      final image = img.Image.fromBytes(width: width, height: height, bytes: rgba.buffer, numChannels: 4);
      var seeThrough = false;
      for (var p = 3; p < width * height * 4 && !seeThrough; p += 4) {
        seeThrough = rgba.getUint8(p) < 250;
      }
      return seeThrough ? img.encodePng(image) : img.encodeJpg(image, quality: 88);
    });
