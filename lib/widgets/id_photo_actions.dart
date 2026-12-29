import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../screens/face_camera_screen.dart';
import '../screens/face_check_screen.dart';
import '../screens/id_photo_screen.dart';
import '../services/exporter.dart';
import '../services/id_photo.dart';
import '../services/scanner.dart' show pickPhoto;
import '../services/storage.dart' show safeFileName;
import '../state/documents_store.dart';
import '../state/id_photo_store.dart';
import 'common.dart';
import 'document_actions.dart' show askToSave;
import 'glass.dart';
import 'segments.dart';

/// Where the photo comes from.
enum _PhotoFrom { selfie, camera, gallery }

/// Makes ID photos from a new photo of a person. Returns the document if a sheet
/// to print was made. With [saysWhere], people hear where they find the photo.
Future<ScanDocument?> makeIdPhoto(BuildContext context, {bool saysWhere = false}) async {
  final from = await showGlassSheet<_PhotoFrom>(
    context,
    title: 'Make ID photos',
    builder: (sheet) => [
      const Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Text('Face a window or a bright light, in front of a plain wall, and tuck long hair behind your '
            'shoulders. The camera says what to do, and takes the photo when everything is right.'),
      ),
      for (final (from, icon, title, note) in const [
        (_PhotoFrom.selfie, Icons.face, 'Take a selfie', 'With the camera on the front'),
        (_PhotoFrom.camera, Icons.photo_camera_outlined, 'Someone else takes it', 'Sharper, with the camera on the back'),
        (_PhotoFrom.gallery, Icons.photo_library_outlined, 'Choose a photo', 'From this phone'),
      ])
        ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(note),
          onTap: () => Navigator.pop(sheet, from),
        ),
    ],
  );
  if (from == null || !context.mounted) return null;
  final navigator = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
  final store = context.read<DocumentsStore>();
  try {
    Portrait? portrait;
    while (portrait == null) {
      final picked = from == _PhotoFrom.gallery
          ? await pickPhoto()
          : await navigator.push(
              MaterialPageRoute<Uint8List>(
                fullscreenDialog: true,
                builder: (_) => FaceCameraScreen(front: from == _PhotoFrom.selfie),
              ),
            );
      if (picked == null) return null;
      final photo = await openPhoto(picked);
      if (!context.mounted) {
        photo.dispose();
        return null;
      }
      final checked = await navigator.push(MaterialPageRoute<Object>(builder: (_) => FaceCheckScreen(photo: photo)));
      if (checked == null || !context.mounted) return null;
      // Anything else means that someone wants to try another photo.
      if (checked is Portrait) portrait = checked;
    }
    final ready = portrait;
    final id = await navigator.push(MaterialPageRoute<String>(builder: (_) => IdPhotoScreen(portrait: ready)));
    if (id != null) return store.byId(id);
    if (saysWhere) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Your photo is under “ID photos”. You can change it there any time.')));
    }
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not open the photo', '$e');
  }
  return null;
}

/// Goes on with a photo that was kept. Returns the document if a sheet to print was
/// made.
Future<ScanDocument?> editIdPhoto(BuildContext context, KeptIdPhoto photo) async {
  final store = context.read<DocumentsStore>(), navigator = Navigator.of(context);
  try {
    final (portrait, clothes) = await withProgress(context, 'Opening the photo…', () => store.idPhotos.open(photo));
    if (!context.mounted) {
      portrait.dispose();
      clothes?.front.dispose();
      clothes?.behind?.dispose();
      return null;
    }
    final id = await navigator.push(
      MaterialPageRoute<String>(builder: (_) => IdPhotoScreen(portrait: portrait, kept: photo, clothes: clothes)),
    );
    return id == null ? null : store.byId(id);
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not open the photo', '$e');
  }
  return null;
}

enum _SaveTo { gallery, file, share }

/// Asks how to save an ID photo, and does that. [make] makes the file, and [note]
/// says more about what is in it.
Future<void> saveIdPhoto(
  BuildContext context, {
  required bool isSeeThrough,
  required Future<Uint8List> Function(PhotoFormat format) make,
  String note = '',
}) async {
  final chosen = await showGlassSheet<(_SaveTo, PhotoFormat)>(
    context,
    title: 'Save the photo',
    builder: (_) => [_SaveChoices(isSeeThrough: isSeeThrough, note: note)],
  );
  if (chosen == null || !context.mounted) return;
  final (to, format) = chosen;
  final messenger = ScaffoldMessenger.of(context);
  final name = safeFileName(DocumentsStore.nameNow('ID photo'), format.extension);
  try {
    if (to == _SaveTo.gallery && !await askToSave(context) || !context.mounted) return;
    final file = await withProgress(context, 'Making the photo…', () async {
      final file = await make(format);
      if (to == _SaveTo.gallery) await Gal.putImageBytes(file, name: 'ID photo');
      return file;
    });
    if (to == _SaveTo.share) return await shareBytes(name, file, format.mimeType, title: 'ID photo');
    if (to == _SaveTo.file && !await saveBytes(name, file, format.mimeType, title: 'Save the ID photo')) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text('Saved ${to == _SaveTo.gallery ? 'to your gallery' : name}. '
            'To put it on a document, open that document and tap “Attach an image”.'),
        duration: const Duration(seconds: 6),
      ));
  } catch (e) {
    if (context.mounted) showMessage(context, 'Could not save the photo', '$e');
  }
}

class _SaveChoices extends StatefulWidget {
  const _SaveChoices({required this.isSeeThrough, required this.note});

  final bool isSeeThrough;
  final String note;

  @override
  State<_SaveChoices> createState() => _SaveChoicesState();
}

class _SaveChoicesState extends State<_SaveChoices> {
  late PhotoFormat _format = widget.isSeeThrough ? PhotoFormat.png : PhotoFormat.jpg;

  @override
  Widget build(BuildContext context) {
    final about = switch (widget.isSeeThrough) {
      false => _format.note,
      _ when _format.isSeeThrough => 'Stays without a background.',
      _ => 'Only PNG can be see-through. Here the background becomes white.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Segments<PhotoFormat>(
            choices: {for (final f in PhotoFormat.values) f: f.label},
            selected: _format,
            onChanged: (format) => setState(() => _format = format),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text(
            '$about${widget.note.isEmpty ? '' : ' ${widget.note}'}',
            style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
        for (final (to, icon, title, note) in [
          if (_format.isPicture) (_SaveTo.gallery, Icons.photo_outlined, 'Save to gallery', 'With your other photos'),
          (_SaveTo.file, Icons.download, 'Save as a file', 'You choose the folder'),
          (_SaveTo.share, Icons.share, 'Share', 'With Messenger, email or another app'),
        ])
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(note),
            onTap: () => Navigator.pop(context, (to, _format)),
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}
