import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'aes.dart';
import 'password_key.dart';

/// What a locked document keeps on the phone. Only its password opens it: the
/// password makes a key, which opens the document's own key, which opens the
/// rest. Nobody can get a forgotten password back.
class DocumentLock {
  const DocumentLock({
    required this.salt,
    required this.rounds,
    required this.key,
    required this.contents,
    this.files = const [],
    this.pages = 0,
  });

  /// Makes the same password give another key in every document.
  final Uint8List salt;
  final int rounds;

  /// The document's own key, sealed with the key from the password.
  final Uint8List key;

  /// Everything about the pages, sealed with the document's own key.
  final Uint8List contents;

  /// The page files, so that it can be deleted without the password.
  final List<String> files;

  /// How many pages it has.
  final int pages;

  /// Tells it apart from other locks. Documents that were one share theirs.
  String get id => [for (final b in salt.take(6)) b.toRadixString(16).padLeft(2, '0')].join();

  /// Where a file is kept while its document is locked: beside it. The name says
  /// for which lock, because two locked documents can have the same page file.
  String sealedFile(String file) => '$file.$id.lock';

  /// The same lock around other pages.
  DocumentLock around(Uint8List contents, List<String> files, int pages) =>
      DocumentLock(salt: salt, rounds: rounds, key: key, contents: contents, files: files, pages: pages);

  Map<String, dynamic> toJson() => {
        'salt': base64Encode(salt),
        'rounds': rounds,
        'key': base64Encode(key),
        'contents': base64Encode(contents),
        'files': files,
        'pages': pages,
      };

  factory DocumentLock.fromJson(Map<String, dynamic> j) => DocumentLock(
        salt: base64Decode(j['salt'] as String),
        rounds: j['rounds'] as int,
        key: base64Decode(j['key'] as String),
        contents: base64Decode(j['contents'] as String),
        files: (j['files'] as List).cast<String>(),
        pages: j['pages'] as int,
      );

  /// How often a new password is hashed: about a second on a phone. Tests use less.
  static int usualRounds = 300000;

  /// A new lock for [password], still around nothing, and the document's own key.
  static Future<(DocumentLock, Uint8List)> create(String password) async {
    final rounds = usualRounds;
    final salt = _random(16), own = _random(32);
    final key = await _passwordKey(password, salt, rounds);
    return (
      DocumentLock(salt: salt, rounds: rounds, key: seal(key, _keyName, own), contents: Uint8List(0)),
      own,
    );
  }

  /// The document's own key, or null if this is not the password.
  Future<Uint8List?> open(String password) async =>
      unseal(await _passwordKey(password, salt, rounds), _keyName, key);

  static const _keyName = 'key';

  static Future<Uint8List> _passwordKey(String password, Uint8List salt, int rounds) =>
      Isolate.run(() => passwordKey(utf8.encode(password), salt, rounds));
}

final _secure = Random.secure();

Uint8List _random(int count) => Uint8List.fromList(List.generate(count, (_) => _secure.nextInt(256)));

/// "SDL1", for a later version that does this another way.
const _mark = [0x53, 0x44, 0x4C, 0x31];
const _start = 4 + 16, _check = 32;

/// Encrypts [data] with AES-256 and adds a check (HMAC-SHA-256), which finds a
/// wrong key and any change. [name] says what the data is: nothing sealed under
/// another name can be put in its place.
Uint8List seal(Uint8List key, String name, Uint8List data) {
  final iv = _random(16);
  final result = Uint8List(_start + data.length + _check)
    ..setAll(0, _mark)
    ..setAll(_mark.length, iv)
    ..setAll(_start, aesCtr(_keyFor(key, 'cipher', name), iv, data));
  return result..setAll(_start + data.length, _checkOf(key, name, result));
}

/// What was sealed, or null if the key is wrong or something was changed.
Uint8List? unseal(Uint8List key, String name, Uint8List sealed) {
  final end = sealed.length - _check;
  if (end < _start || !sameBytes(Uint8List.sublistView(sealed, 0, _mark.length), _mark)) return null;
  if (!sameBytes(Uint8List.sublistView(sealed, end), _checkOf(key, name, sealed))) return null;
  final iv = Uint8List.sublistView(sealed, _mark.length, _start);
  return aesCtr(_keyFor(key, 'cipher', name), iv, Uint8List.sublistView(sealed, _start, end));
}

List<int> _checkOf(Uint8List key, String name, Uint8List sealed) => Hmac(sha256, _keyFor(key, 'check', name))
    .convert(Uint8List.sublistView(sealed, 0, sealed.length - _check))
    .bytes;

Uint8List _keyFor(Uint8List key, String use, String name) =>
    Uint8List.fromList(Hmac(sha256, key).convert(utf8.encode('$use:$name')).bytes);

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var different = 0;
  for (var i = 0; i < a.length; i++) {
    different |= a[i] ^ b[i];
  }
  return different == 0;
}

/// Told how many files are finished, of how many.
typedef OnFiles = void Function(int done, int total);

/// Seals the given files, except what is sealed already: a page file never
/// changes, so a sealed one is never out of date. The readable files stay.
Future<void> sealFiles(
  String root,
  DocumentLock lock,
  Uint8List key,
  Iterable<String> files, {
  OnFiles? onFiles,
}) async =>
    _inGroups(await _sealable(_jobs(root, lock, files)), onFiles, (group) => _sealGroup(key, group));

/// Makes the given files readable. A damaged one is left out. The sealed files
/// stay.
Future<void> openFiles(
  String root,
  DocumentLock lock,
  Uint8List key,
  Iterable<String> files, {
  OnFiles? onFiles,
}) async =>
    _inGroups(await _openable(_jobs(root, lock, files)), onFiles, (group) => _openGroup(key, group));

/// Waits until the given files are safely stored. For readable copies that will
/// be the only ones.
Future<void> keepFiles(String root, Iterable<String> files) {
  final paths = [for (final file in files) '$root/$file'];
  return Isolate.run(() {
    for (final path in paths) {
      if (!_exists(path)) continue;
      final file = File(path).openSync(mode: FileMode.append);
      try {
        file.flushSync();
      } finally {
        file.closeSync();
      }
    }
  });
}

typedef _Job = ({String name, String open, String sealed});

List<_Job> _jobs(String root, DocumentLock lock, Iterable<String> files) =>
    [for (final file in files) (name: file, open: '$root/$file', sealed: '$root/${lock.sealedFile(file)}')];

/// Several files at a time, so that a long document doesn't take long.
Future<void> _inGroups(List<_Job> jobs, OnFiles? onFiles, Future<void> Function(List<_Job> group) run) async {
  var next = 0, done = 0;
  Future<void> work() async {
    while (next < jobs.length) {
      final group = jobs.sublist(next, min(next + 6, jobs.length));
      next += group.length;
      await run(group);
      onFiles?.call(done += group.length, jobs.length);
    }
  }

  await Future.wait([for (var i = 0; i < 3; i++) work()]);
}

bool _exists(String path) => File(path).existsSync();

// On their own, so the isolates only get what they need.
Future<List<_Job>> _sealable(List<_Job> jobs) =>
    Isolate.run(() => [for (final job in jobs) if (_exists(job.open) && !_exists(job.sealed)) job]);
Future<List<_Job>> _openable(List<_Job> jobs) =>
    Isolate.run(() => [for (final job in jobs) if (_exists(job.sealed) && !_exists(job.open)) job]);
Future<void> _sealGroup(Uint8List key, List<_Job> group) => Isolate.run(() {
      for (final job in group) {
        _sealFile(key, job);
      }
    });
Future<void> _openGroup(Uint8List key, List<_Job> group) => Isolate.run(() {
      for (final job in group) {
        final data = unseal(key, job.name, File(job.sealed).readAsBytesSync());
        if (data != null) File(job.open).writeAsBytesSync(data);
      }
    });

/// The sealed file only gets its name when it is complete and opens again:
/// what has one beside it can be deleted.
void _sealFile(Uint8List key, _Job job) {
  final data = File(job.open).readAsBytesSync();
  final draft = File('${job.sealed}.new')..writeAsBytesSync(seal(key, job.name, data), flush: true);
  final again = unseal(key, job.name, draft.readAsBytesSync());
  if (again == null || !sameBytes(again, data)) throw FileSystemException('A page could not be locked', job.name);
  draft.renameSync(job.sealed);
}
