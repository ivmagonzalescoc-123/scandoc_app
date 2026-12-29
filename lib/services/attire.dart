import 'dart:ui' as ui;

import 'package:flutter/services.dart';

/// Clothes for an ID photo. The pictures are made by design/attire, and measured
/// in heads: the height of the head on the photo is 1.
enum Attire {
  suitBlack('Black suit', 'suit_black'),
  suitNavy('Navy suit', 'suit_navy'),
  suitGray('Gray suit', 'suit_gray'),
  shirtTie('Shirt and tie', 'shirt_tie'),
  polo('Polo shirt', 'polo_navy'),
  shirtBlue('Blue shirt', 'shirt_blue'),
  barong('Barong', 'barong'),
  blazerBlack('Black blazer', 'blazer_black', isOpen: true),
  blazerNavy('Navy blazer', 'blazer_navy'),
  blazerBeige('Beige blazer', 'blazer_beige', isOpen: true),
  blouse('White collar', 'blouse');

  const Attire(this.label, this._file, {this.isOpen = false});

  final String label, _file;

  /// Without a collar, so there is nothing behind the neck.
  final bool isOpen;

  String get asset => 'assets/attire/$_file.webp';
  String get _behind => 'assets/attire/${_file}_back.webp';

  /// How wide and high the pictures are, and how far they start above the chin.
  static const width = 2.7, height = 1.8, above = 0.05;

  /// The lowest place where the picture is still there.
  static const bottom = height - above;

  Future<AttirePictures> open() async =>
      (front: await _open(asset), behind: isOpen ? null : await _open(_behind));

  static Future<ui.Image> _open(String asset) async {
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    return image;
  }
}

/// The clothes, and the inside of the collar, which is behind the neck.
typedef AttirePictures = ({ui.Image front, ui.Image? behind});
