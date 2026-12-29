import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart' show MediaSettings;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import 'face.dart';
import 'scanner.dart' show CameraDeniedException;

/// What the camera sees at one moment, upright and [size] large.
typedef FaceSight = ({List<FaceShape> faces, FaceLight? light, Size size});

/// The phone's camera inside ScanDoc, which looks for a face before the photo is
/// taken. Nothing it sees is kept or sent anywhere, except the photo itself.
class FaceCamera {
  FaceCamera._(this._controller, {required this.canSwitch});

  final CameraController _controller;

  /// Whether there is a camera on both sides.
  final bool canSwitch;

  FaceDetector? _detector;
  bool _closed = false;

  /// The one before has to be closed, or closing it stops the new one too.
  static Future<void> _before = Future.value();

  /// Asks for the camera the first time. Throws a [CameraDeniedException] if that
  /// was refused.
  static Future<FaceCamera> open({required bool front}) async {
    await _before;
    final all = await availableCameras();
    final sides = {for (final camera in all) camera.lensDirection};
    final wanted = front ? CameraLensDirection.front : CameraLensDirection.back;
    // The first one of a side is its main camera.
    final camera = all.where((c) => c.lensDirection == wanted).firstOrNull ?? all.firstOrNull;
    if (camera == null) throw CameraException('none', 'This phone has no camera.');
    final controller = _PhotoController(camera);
    try {
      await controller.initialize();
    } on CameraException catch (e) {
      unawaited(controller.dispose().catchError((_) {}));
      if (e.code.startsWith('CameraAccess')) throw CameraDeniedException();
      rethrow;
    }
    return FaceCamera._(
      controller,
      canSwitch: sides.containsAll(const [CameraLensDirection.front, CameraLensDirection.back]),
    );
  }

  /// What the camera sees, with [child] over exactly that.
  Widget preview({required Widget child}) => CameraPreview(_controller, child: child);

  /// Tells again and again what is there, as fast as the phone can look. If the
  /// phone can't, it says null once: people can still take the photo themselves.
  Future<void> watch(void Function(FaceSight? sight) onSight) async {
    final detector = _detector = FaceDetector(
      options: FaceDetectorOptions(enableClassification: true, enableLandmarks: true, minFaceSize: 0.2),
    );
    var busy = false, failed = 0;
    try {
      await _controller.startImageStream((frame) async {
        // Pictures that come while it looks at one are skipped.
        if (busy || _closed || failed > 4 || frame.planes.length != 1) return;
        busy = true;
        try {
          final sight = await _look(detector, frame);
          if (!_closed) onSight(sight);
          failed = 0;
        } catch (_) {
          if (++failed > 4 && !_closed) onSight(null);
        } finally {
          busy = false;
        }
      });
    } on CameraException {
      if (!_closed) onSight(null);
    }
  }

  Future<FaceSight> _look(FaceDetector detector, CameraImage frame) async {
    final (width, height, bytes) = (frame.width, frame.height, frame.planes.single.bytes);
    final turns = _turns, sideways = turns.isOdd;
    final faces = shapeFaces(await detector.processImage(InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(width.toDouble(), height.toDouble()),
        rotation: InputImageRotation.values[turns],
        format: InputImageFormat.nv21,
        bytesPerRow: width,
      ),
    )));
    final (wide, high) = sideways ? (height, width) : (width, height);
    return (
      faces: faces,
      light: faces.isEmpty
          ? null
          : measureLight((x, y) => bytes[uprightPixel(x, y, width, height, turns)] / 255, wide, high, faces.first.box),
      size: Size(wide.toDouble(), high.toDouble()),
    );
  }

  /// How many quarter turns clockwise put the camera's pictures upright.
  int get _turns {
    final phone = switch (_controller.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 1,
      DeviceOrientation.portraitDown => 2,
      DeviceOrientation.landscapeRight => 3,
    };
    final camera = _controller.description, sensor = camera.sensorOrientation ~/ 90;
    return (camera.lensDirection == CameraLensDirection.front ? sensor + phone : sensor - phone) % 4;
  }

  /// Takes the photo, as large as the camera can.
  Future<Uint8List> take() async {
    final file = File((await _controller.takePicture()).path);
    final photo = await file.readAsBytes();
    try {
      await file.delete();
    } on FileSystemException {
      // Android clears it with the app's cache.
    }
    return photo;
  }

  Future<void> close() => _closed ? _before : _before = _close();

  Future<void> _close() async {
    _closed = true;
    try {
      if (_controller.value.isStreamingImages) await _controller.stopImageStream();
      await _controller.dispose();
      await _detector?.close();
    } catch (_) {
      // It goes with the screen anyway.
    }
  }
}

/// Where the pixel at [x], [y] of the upright picture is in the camera's own, a
/// picture of [width] by [height] that needs [turns] quarter turns clockwise.
int uprightPixel(int x, int y, int width, int height, int turns) {
  final (across, down) = switch (turns) {
    1 => (y, height - 1 - x),
    2 => (width - 1 - x, height - 1 - y),
    3 => (width - 1 - y, x),
    _ => (x, y),
  };
  return down * width + across;
}

/// The package only offers one size for all it makes, but looking for a face
/// needs small pictures and the photo a large one. Without a size, Android picks
/// what is best for each: all of them 4:3, so they show the same.
class _PhotoController extends CameraController {
  _PhotoController(CameraDescription camera)
      : super(camera, ResolutionPreset.max, enableAudio: false, imageFormatGroup: ImageFormatGroup.nv21);

  @override
  MediaSettings get mediaSettings => const MediaSettings();
}
