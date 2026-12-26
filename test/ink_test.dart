import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scandoc/models.dart';
import 'package:scandoc/services/ink.dart';
import 'package:scandoc/services/marks.dart';

/// Where a hand goes for a signature, on an area 100 high.
const _way = [
  [
    30, 40, 22, 28, 38, 12, 58, 14, 55, 45, 40, 78, 22, 88, 14, 76, 30, 62, 60, 52, 78, 40, 84, 50, 80, 60, 90, 60, //
    100, 42, 106, 58, 114, 42, 120, 58, 132, 58, 142, 24, 134, 16, 130, 40, 136, 60, 150, 52, 158, 42, 152, 60, //
    164, 58, 176, 40, 180, 60, 198, 50, 240, 38, 285, 44,
  ],
  [60, 84, 140, 76, 260, 70, 200, 82],
  [112, 26],
];

/// Signs like a finger: slower in the turns, a little shaky, and 120 touches a
/// second. In heights of the signing area.
Signature handSigned({InkLine line = InkLine.fountain, double thickness = 0.02, int color = Signature.black}) {
  final random = math.Random(4);
  final strokes = <List<double>>[], forces = <List<double>>[];
  for (final way in _way) {
    final at = [for (var i = 0; i < way.length; i += 2) Offset(way[i] / 100, way[i + 1] / 100)];
    final path = <Offset>[];
    for (var i = 0; i + 1 < at.length; i++) {
      final a = at[math.max(0, i - 1)], b = at[i], c = at[i + 1], d = at[math.min(at.length - 1, i + 2)];
      for (var t = 0.0; t < 1; t += 0.01) {
        path.add((b * 2 + (c - a) * t + (a * 2 - b * 5 + c * 4 - d) * t * t + (b * 3 - a - c * 3 + d) * t * t * t) / 2);
      }
    }
    path.add(at.last);

    final stroke = <double>[], force = <double>[];
    var walked = 0.0, next = 0.0, speed = 0.4, kept = 1.0;
    for (var i = 0; i < path.length; i++) {
      if (i > 0) walked += (path[i] - path[i - 1]).distance;
      if (i > 2 && i + 3 < path.length) {
        final into = path[i] - path[i - 3], out = path[i + 3] - path[i];
        final turn = (math.atan2(into.dx * out.dy - into.dy * out.dx, into.dx * out.dx + into.dy * out.dy)).abs();
        final bend = turn / math.max(into.distance, 1e-6);
        speed += ((1.5 / math.pow(bend + 0.15, 1 / 3)).clamp(0.5, 5.0) - speed) * 0.08;
      }
      if (walked < next && i + 1 < path.length) continue;
      next = walked + speed / 120;
      double shake() => (random.nextDouble() - 0.5) * 0.004;
      stroke.addAll([path[i].dx + shake(), path[i].dy + shake()]);
      kept += (forceAt(speed) - kept) * 0.4;
      force.add(kept);
    }
    final (points, weights) = steady(stroke, force);
    strokes.add(points);
    forces.add(weights);
  }
  return Signature(strokes: strokes, color: color, ink: SignatureInk(line: line, thickness: thickness, forces: forces));
}

Future<ByteData> _render(Signature signature, int width, int height, {String? name, Color paper = Colors.white}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawColor(paper, BlendMode.src);
  drawSignature(canvas, signature, width.toDouble());
  final image = await recorder.endRecording().toImage(width, height);
  final folder = Platform.environment['SCANDOC_SHOTS'];
  if (folder != null && name != null) {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$folder/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  }
  return (await image.toByteData())!;
}

void main() {
  /// How many pixels in this column are at least half covered with ink.
  int covered(ByteData pixels, int width, int height, int x) =>
      [for (var y = 0; y < height; y++) pixels.getUint8((y * width + x) * 4)].where((v) => v < 136).length;

  /// A line straight to the right, faster towards its end.
  Signature straight(InkLine line, {int color = 0xFF000000, List<List<double>>? strokes}) => Signature(
        strokes: strokes ?? [[for (var i = 0; i <= 20; i++) ...[0.05 + i * 0.045, 0.25]]],
        color: color,
        ink: SignatureInk(line: line, thickness: 0.05, forces: [
          for (final s in strokes ?? [List.filled(42, 0.0)]) [for (var i = 0; i < s.length ~/ 2; i++) 0.9 - i * 0.03],
        ]),
      );

  testWidgets('ink is wide where the pen was slow, and ends in a point', (tester) async {
    await tester.runAsync(() async {
      for (final line in [InkLine.fountain, InkLine.brush]) {
        final pixels = await _render(straight(line), 1000, 500);
        int at(int x) => covered(pixels, 1000, 500, x);
        expect(at(300), greaterThan(at(650) * 1.2), reason: line.label);
        expect(at(650), greaterThan(at(900)), reason: line.label);
        // The old look: as wide at the end as anywhere, with a round cap.
        expect(at(945), lessThan(at(300) * 0.2), reason: line.label);
        expect(at(960), 0, reason: line.label);
      }
      final pen = await _render(straight(InkLine.ballpoint), 1000, 500);
      expect(covered(pen, 1000, 500, 300), lessThan(covered(pen, 1000, 500, 700) * 1.6));
    });
  });

  testWidgets('a flat nib is thin along its edge and wide across it', (tester) async {
    await tester.runAsync(() async {
      List<double> way(double angle) => [
            for (var i = 0; i <= 20; i++) ...[0.5 + (i - 10) * 0.03 * math.cos(angle), 0.5 + (i - 10) * 0.03 * math.sin(angle)],
          ];
      Future<int> ink(double angle) async {
        final pixels = await _render(straight(InkLine.calligraphy, strokes: [way(angle)]), 500, 500);
        return [for (var x = 0; x < 500; x++) covered(pixels, 500, 500, x)].reduce((a, b) => a + b);
      }

      expect(await ink(50 * math.pi / 180), greaterThan(await ink(-40 * math.pi / 180) * 4));
    });
  });

  testWidgets('see-through ink is even, also where lines cross or turn back', (tester) async {
    await tester.runAsync(() async {
      for (final line in InkLine.values) {
        final signature = trimSignature(handSigned(line: line, thickness: 0.05, color: 0x80000000))!;
        final pixels = await _render(signature, 1400, 420);
        final darkest = [for (var i = 0; i < 1400 * 420; i++) pixels.getUint8(i * 4)].reduce(math.min);
        expect(darkest, closeTo(127, 2), reason: line.label);

        // Straight back over itself: no hole at the turn or along the way.
        final back = await _render(
          straight(line, strokes: [[0.1, 0.25, 0.5, 0.25, 0.9, 0.25, 0.5, 0.252, 0.1, 0.254]]),
          1000,
          500,
        );
        for (var x = 200; x < 890; x += 5) {
          final column = [for (var y = 0; y < 500; y++) back.getUint8((y * 1000 + x) * 4) < 136];
          final first = column.indexOf(true), last = column.lastIndexOf(true);
          expect(column.sublist(first, last + 1), everyElement(isTrue), reason: '${line.label} at $x');
        }
      }
    });
  });

  test('a shaky line is steadied and keeps its ends', () {
    final random = math.Random(1);
    final shaky = [for (var i = 0; i <= 100; i++) ...[i * 0.01, 0.5 + (i % 100 == 0 ? 0 : random.nextDouble() - 0.5) * 0.01]];
    final (points, forces) = steady(shaky, List.filled(101, 0.6));
    double wobble(List<double> line) =>
        [for (var i = 1; i < line.length; i += 2) (line[i] - 0.5).abs()].reduce((a, b) => a + b) / (line.length / 2);
    expect(wobble(points), lessThan(wobble(shaky) / 2));
    expect([points.first, points[points.length - 2]], [0, closeTo(1, 0.0001)]);
    expect(forces, hasLength(points.length ~/ 2));
    expect(forces, everyElement(closeTo(0.6, 0.0001)));
  });

  testWidgets('a sharp turn near a thin end leaves no gap', (tester) async {
    await tester.runAsync(() async {
      for (final line in InkLine.values) {
        // Down, and back up over almost the same place, ending just after a hook.
        final pixels = await _render(
          straight(line, strokes: [[0.2, 0.1, 0.5, 0.25, 0.8, 0.4, 0.795, 0.38, 0.8, 0.36]]),
          1000,
          500,
        );
        final seen = <int>{}, inked = <int>{
          for (var i = 0; i < 1000 * 500; i++)
            if (pixels.getUint8(i * 4) < 200) i,
        };
        final next = [inked.first];
        while (next.isNotEmpty) {
          final at = next.removeLast();
          if (!inked.contains(at) || !seen.add(at)) continue;
          for (final dy in [-1, 0, 1]) {
            for (final dx in [-1, 0, 1]) {
              next.add(at + dy * 1000 + dx);
            }
          }
        }
        expect(seen.length, inked.length, reason: '${line.label} is in one piece');
      }
    });
  });

  test('taps and lines without a length draw nothing strange', () {
    for (final line in InkLine.values) {
      for (final stroke in [
        <double>[],
        [0.5, 0.5],
        [0.5, 0.5, 0.5, 0.5, 0.5, 0.5],
        [0.5, 0.5, 0.505, 0.5],
        [0.1, 0.1, 0.9, 0.1, 0.1, 0.1],
      ]) {
        final (points, forces) = steady(stroke, List.filled(stroke.length ~/ 2, 1));
        final path = Path();
        addInk(path, points, forces, line, 0.02, 100);
        final area = path.getBounds();
        expect(area.isFinite && !area.hasNaN, isTrue);
        expect(area.isEmpty, stroke.isEmpty, reason: '${line.label} $stroke');
      }
    }
  });

  testWidgets('a whole signature in every line type', (tester) async {
    await tester.runAsync(() async {
      for (final line in InkLine.values) {
        final signature = trimSignature(handSigned(line: line))!;
        final pixels = await _render(signature, 1400, 420, name: 'ink-${line.name}');
        final inked = [for (var x = 0; x < 1400; x += 10) covered(pixels, 1400, 420, x)].where((n) => n > 0);
        expect(inked.length, greaterThan(130), reason: line.label);
      }
    });
  });

  test('a signature is short to write down and quick to draw', () {
    final signature = trimSignature(handSigned())!;
    expect(jsonEncode(signature).length, lessThan(16000));
    final read = Signature.fromJson(jsonDecode(jsonEncode(signature)));
    expect(read.strokes.length, signature.strokes.length);
    expect(read.ink.forces.first.first, closeTo(signature.ink.forces.first.first, 0.01));
    final watch = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      inkPath(signature.strokes, signature.ink, 1000);
    }
    // Far less than a frame each, on a computer.
    expect(watch.elapsedMilliseconds / 20, lessThan(20));
  });
}
