// The pdf package leaves out the parts below, so they come from its inside.
// Run the tests after an update of the package.
// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/src/pdf/format/bool.dart';
import 'package:pdf/src/pdf/format/dict.dart';
import 'package:pdf/src/pdf/format/num.dart';
import 'package:pdf/src/pdf/format/object_base.dart';
import 'package:pdf/src/pdf/format/string.dart';

import 'aes.dart';

/// Locks a PDF with a password, with AES-256 as in PDF 2.0 (ISO 32000-2,
/// security handler revision 6). Adobe Reader, Chrome, Android and iOS open it.
class PdfPassword extends PdfEncryption {
  PdfPassword(super.pdfDocument, String password, {Random? random}) : _random = random ?? Random.secure() {
    final word = utf8.encode(password);
    if (word.isEmpty || word.length > 127) throw ArgumentError('A PDF password has 1 to 127 characters');
    _key = _bytes(32);

    // The same password opens it for reading and for changing everything.
    final (user, userKey) = _lock(word, Uint8List(0));
    final (owner, ownerKey) = _lock(word, user);

    final rights = Uint8List(16)..setAll(12, _bytes(4));
    ByteData.sublistView(rights)
      ..setInt32(0, _everything, Endian.little)
      ..setInt32(4, -1, Endian.little);
    rights.setAll(8, ascii.encode('Tadb'));
    final sealed = aesCbc(_key, Uint8List(16), rights);

    PdfString text(Uint8List value) => PdfString(value, format: PdfStringFormat.binary, encrypted: false);
    params
      ..['/Filter'] = const PdfName('/Standard')
      ..['/V'] = const PdfNum(5)
      ..['/R'] = const PdfNum(6)
      ..['/Length'] = const PdfNum(256)
      ..['/CF'] = PdfDict.values({
        '/StdCF': PdfDict.values({
          '/Type': const PdfName('/CryptFilter'),
          '/AuthEvent': const PdfName('/DocOpen'),
          '/CFM': const PdfName('/AESV3'),
          '/Length': const PdfNum(32),
        }),
      })
      ..['/StmF'] = const PdfName('/StdCF')
      ..['/StrF'] = const PdfName('/StdCF')
      ..['/U'] = text(user)
      ..['/UE'] = text(userKey)
      ..['/O'] = text(owner)
      ..['/OE'] = text(ownerKey)
      ..['/Perms'] = text(sealed)
      ..['/P'] = const PdfNum(_everything)
      ..['/EncryptMetadata'] = const PdfBool(true);
  }

  /// Printing, copying and changing are all allowed.
  static const _everything = -4;

  final Random _random;
  late final Uint8List _key;

  Uint8List _bytes(int count) => Uint8List.fromList(List.generate(count, (_) => _random.nextInt(256)));

  /// What checks the password, and the file's key locked with it.
  (Uint8List, Uint8List) _lock(Uint8List word, Uint8List user) {
    final check = _bytes(8), salt = _bytes(8);
    return (
      Uint8List.fromList([..._hash(word, check, user), ...check, ...salt]),
      aesCbc(_hash(word, salt, user), Uint8List(16), _key),
    );
  }

  /// Algorithm 2.B: slow on purpose, so guessing passwords takes long.
  static Uint8List _hash(Uint8List word, Uint8List salt, Uint8List user) {
    var k = Uint8List.fromList(sha256.convert([...word, ...salt, ...user]).bytes);
    for (var round = 1;; round++) {
      final once = [...word, ...k, ...user];
      final many = Uint8List(once.length * 64);
      for (var i = 0; i < 64; i++) {
        many.setAll(i * once.length, once);
      }
      final e = aesCbc(Uint8List.sublistView(k, 0, 16), Uint8List.sublistView(k, 16, 32), many);
      final next = switch (e.take(16).fold(0, (sum, b) => sum + b) % 3) {
        0 => sha256,
        1 => sha384,
        _ => sha512,
      };
      k = Uint8List.fromList(next.convert(e).bytes);
      if (round >= 64 && e.last <= round - 32) return k.sublist(0, 32);
    }
  }

  /// How long [encrypt] makes data of this length: a random start, and the end
  /// filled up to a whole block.
  static int lengthOf(int length) => 16 + (length ~/ 16 + 1) * 16;

  @override
  Uint8List encrypt(Uint8List input, PdfObjectBase object) {
    final fill = 16 - input.length % 16;
    final full = Uint8List(input.length + fill)
      ..setAll(0, input)
      ..fillRange(input.length, input.length + fill, fill);
    final iv = _bytes(16);
    return Uint8List(16 + full.length)
      ..setAll(0, iv)
      ..setAll(16, aesCbc(_key, iv, full));
  }
}
