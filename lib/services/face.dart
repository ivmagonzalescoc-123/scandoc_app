import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import 'cut_out.dart';

/// A face in a photo, in pixels. Left and right are as someone sees the photo.
class FaceShape {
  const FaceShape({
    required this.box,
    required this.leftEye,
    required this.rightEye,
    required this.chin,
    this.width,
    this.turned = 0,
    this.nodding = 0,
    this.eyesOpen,
  });

  final Rect box;
  final Offset leftEye, rightEye, chin;

  /// From one side of the face to the other, below the eyes.
  final double? width;

  /// How far it looks to a side, and up or down, in degrees.
  final double turned, nodding;

  /// How open the most closed eye is, from 0 to 1. Null if it isn't known.
  final double? eyesOpen;

  /// What Google's tool found.
  factory FaceShape.from(Face face) {
    Offset? place(FaceLandmarkType type) => switch (face.landmarks[type]) {
          final mark? => Offset(mark.position.x.toDouble(), mark.position.y.toDouble()),
          _ => null,
        };
    final box = face.boundingBox;
    final eyes = [
      place(FaceLandmarkType.leftEye) ?? box.topLeft + Offset(box.width * 0.7, box.height * 0.42),
      place(FaceLandmarkType.rightEye) ?? box.topLeft + Offset(box.width * 0.3, box.height * 0.42),
    ]..sort((a, b) => a.dx.compareTo(b.dx));
    final edge = [
      for (final p in face.contours[FaceContourType.face]?.points ?? const []) Offset(p.x.toDouble(), p.y.toDouble()),
    ];
    // The chin is the point of the outline that is furthest below the eyes.
    final level = eyes[1] - eyes[0], down = Offset(-level.dy, level.dx) / math.max(1, level.distance);
    final across = level / math.max(1, level.distance);
    double along(Offset p, Offset way) => p.dx * way.dx + p.dy * way.dy;
    edge.sort((a, b) => along(a, down).compareTo(along(b, down)));
    final sides = [for (final p in edge) along(p, across)]..sort();
    final open = [?face.leftEyeOpenProbability, ?face.rightEyeOpenProbability];
    return FaceShape(
      box: box,
      leftEye: eyes[0],
      rightEye: eyes[1],
      chin: edge.isEmpty ? box.bottomCenter : edge.last,
      width: sides.length < 8 ? null : sides.last - sides.first,
      turned: face.headEulerAngleY ?? 0,
      nodding: face.headEulerAngleX ?? 0,
      eyesOpen: open.isEmpty ? null : open.reduce(math.min),
    );
  }

  FaceShape scaled(double by) => FaceShape(
        box: Rect.fromLTRB(box.left * by, box.top * by, box.right * by, box.bottom * by),
        leftEye: leftEye * by,
        rightEye: rightEye * by,
        chin: chin * by,
        width: width == null ? null : width! * by,
        turned: turned,
        nodding: nodding,
        eyesOpen: eyesOpen,
      );

  bool get isStraight => turned.abs() < 13 && nodding.abs() < 16 && place.lean.abs() < 0.3;

  bool get hasOpenEyes => (eyesOpen ?? 1) > 0.35;

  /// The chin, the size and how far the head leans. Eyes are halfway between the
  /// chin and the top of a head, and a face is two thirds as wide as a head is
  /// high.
  HeadPlace get place {
    final level = rightEye - leftEye, lean = math.atan2(level.dy, level.dx);
    final middle = (leftEye + rightEye) / 2, cos = math.cos(lean), sin = math.sin(lean);
    final from = chin - middle;
    final below = from.dy * cos - from.dx * sin, beside = from.dx * cos + from.dy * sin;
    final high = math.max(1.0, below) * 2;
    final size = width == null ? high : high * 0.7 + width! / 0.66 * 0.3;
    // A face that looks to a side a bit has its neck between the eyes and chin.
    return (chinX: chin.dx - beside / 2 * cos, chinY: chin.dy - beside / 2 * sin, size: size, lean: lean);
  }
}

/// How the light falls on a face, from 0 to 1.
typedef FaceLight = ({double bright, double burnt, double uneven, double sharp});

/// Measures the light in the middle of a face, from pixels of the photo.
FaceLight readLight(Uint8List rgba, int width, int height, Rect face) => measureLight((x, y) {
      final p = (y * width + x) * 4;
      return (rgba[p] * 0.299 + rgba[p + 1] * 0.587 + rgba[p + 2] * 0.114) / 255;
    }, width, height, face);

/// The same for any picture: [light] gives how bright a pixel is, from 0 to 1.
FaceLight measureLight(double Function(int x, int y) light, int width, int height, Rect face) {
  final area = Rect.fromLTRB(
    face.left + face.width * 0.16,
    face.top + face.height * 0.18,
    face.right - face.width * 0.16,
    face.bottom - face.height * 0.08,
  ).intersect(Rect.fromLTWH(1, 1, width - 2, height - 2));
  if (area.width < 8 || area.height < 8) return (bright: 0.5, burnt: 0, uneven: 0, sharp: 1);
  final all = <double>[], middle = area.center.dx;
  var left = 0.0, right = 0.0, lefts = 0, rights = 0, burnt = 0, edges = 0.0;
  final step = math.max(1, area.width ~/ 120);
  for (var y = area.top.ceil(); y < area.bottom.floor(); y += step) {
    for (var x = area.left.ceil(); x < area.right.floor(); x += step) {
      final here = light(x, y);
      all.add(here);
      if (here > 0.965) burnt++;
      if (x < middle) {
        left += here;
        lefts++;
      } else {
        right += here;
        rights++;
      }
      final change = (4 * here - light(x - 1, y) - light(x + 1, y) - light(x, y - 1) - light(x, y + 1)).abs();
      edges += change;
    }
  }
  all.sort();
  final (l, r) = (left / math.max(1, lefts), right / math.max(1, rights));
  // The lightest parts tell how much light there is on any skin.
  return (
    bright: all[(all.length * 0.92).floor()],
    burnt: burnt / all.length,
    uneven: (l - r).abs() / math.max(0.05, math.max(l, r)),
    sharp: edges / all.length / math.max(0.05, all[all.length ~/ 2]),
  );
}

/// When the light on a face isn't good.
const _dark = 0.36, _burnt = 0.18, _uneven = 0.38;

/// What the live camera asks for, one thing at a time, before it takes the photo.
enum FaceAdvice {
  nobody('Put your face in the oval'),
  others('Only one person at a time'),
  closer('Come closer'),
  further('Move back a little'),
  middle('Put your face in the middle'),
  dark('More light: face a window or a lamp'),
  bright('Too bright: step back from the light'),
  shade('Turn until the light comes from the front'),
  straight('Look straight into the camera'),
  eyes('Open your eyes'),
  still('Hold still'),
  good('Perfect! Hold still');

  const FaceAdvice(this.label);

  final String label;
}

/// Where the head should be in what the camera sees, from its hair to its chin.
/// All of it is in parts of the height, so it is the same for every camera. The
/// shoulders need room below and beside it.
const headGuide = (top: 0.19, chin: 0.57);

/// Tells what is still wrong. [size] is that of what the camera sees, and
/// [before] the face a moment ago.
FaceAdvice adviseFace(List<FaceShape> faces, FaceLight? light, Size size, {FaceShape? before}) {
  if (faces.isEmpty) return FaceAdvice.nobody;
  final face = faces.first, head = face.place, high = head.size / size.height;
  // Someone far behind is no problem: the background goes.
  if (faces.length > 1 && faces[1].box.width > face.box.width * 0.45) return FaceAdvice.others;
  final wanted = (headGuide.top + headGuide.chin) / 2;
  if (high < 0.29) return FaceAdvice.closer;
  if (high > 0.47) return FaceAdvice.further;
  final beside = (head.chinX - size.width / 2).abs() / size.height;
  final off = (head.chinY / size.height - high / 2 - wanted).abs();
  if (beside > 0.08 || off > 0.1) return FaceAdvice.middle;
  if (light != null) {
    if (light.bright < _dark) return FaceAdvice.dark;
    if (light.burnt > _burnt) return FaceAdvice.bright;
    if (light.uneven > _uneven) return FaceAdvice.shade;
  }
  if (!face.isStraight) return FaceAdvice.straight;
  if (!face.hasOpenEyes) return FaceAdvice.eyes;
  if (before == null || (before.chin - face.chin).distance > size.height * 0.025) return FaceAdvice.still;
  return FaceAdvice.good;
}

/// One thing to look at in a photo. [tip] says how to do better.
typedef PhotoCheck = ({String title, bool good, String tip});

/// Whether a photo can become a good ID photo. [size] is that of the photo.
List<PhotoCheck> checkPhoto(List<FaceShape> faces, FaceLight? light, Size size) {
  if (faces.isEmpty) {
    return const [
      (title: 'No face found', good: false, tip: 'Look straight into the camera, with your whole head in the photo.'),
    ];
  }
  final face = faces.first, head = face.place;
  final room = face.box.left > 4 && face.box.right < size.width - 4 && head.chinY - head.size * 1.02 > 0;
  return [
    if (faces.length > 1)
      (title: 'More than one face', good: false, tip: 'Only one person can be in an ID photo.')
    else
      (title: 'Face found', good: true, tip: ''),
    if (light != null) ...[
      if (light.bright < _dark)
        (title: 'Too dark', good: false, tip: 'Face a window, or stand below a bright light.')
      else if (light.burnt > _burnt)
        (title: 'Too bright', good: false, tip: 'Step back from the lamp, or out of the sun.')
      else if (light.uneven > _uneven)
        (title: 'One side is in the shade', good: false, tip: 'Turn until the light comes from the front.')
      else
        (title: 'Good light', good: true, tip: ''),
    ],
    face.isStraight
        ? (title: 'Looking straight', good: true, tip: '')
        : (title: 'Not looking straight', good: false, tip: 'Hold the phone as high as your eyes, and look into the camera.'),
    face.hasOpenEyes
        ? (title: 'Eyes open', good: true, tip: '')
        : (title: 'Eyes closed', good: false, tip: 'Try once more with your eyes open.'),
    if (!room)
      (title: 'Part of the head is missing', good: false, tip: 'Hold the phone further away, with room above your hair.')
    else if (head.size < 330)
      (title: 'Too far away', good: false, tip: 'Come closer, so the print will be sharp.')
    else if (light != null && light.sharp < 0.012)
      (title: 'Not sharp', good: false, tip: 'Hold the phone still, and clean its lens.')
    else
      (title: 'Close enough and sharp', good: true, tip: ''),
  ];
}

/// The largest face first: that is the person in front.
List<FaceShape> shapeFaces(List<Face> faces) => [for (final face in faces) FaceShape.from(face)]
  ..sort((a, b) => (b.box.width * b.box.height).compareTo(a.box.width * a.box.height));

/// Finds the faces in a picture file, the largest first. Works on the phone,
/// without internet.
Future<List<FaceShape>> findFaces(String file) async {
  final detector = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: true,
      enableLandmarks: true,
      enableContours: true,
      minFaceSize: 0.15,
      performanceMode: FaceDetectorMode.accurate,
    ),
  );
  try {
    return shapeFaces(await detector.processImage(InputImage.fromFilePath(file)));
  } finally {
    await detector.close();
  }
}
