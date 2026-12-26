import 'dart:typed_data';

/// Encrypts whole blocks of 16 bytes with AES, each mixed with the one before
/// (CBC). The key is 16 or 32 bytes.
///
/// The packages for this take minutes for a PDF of 200 MB. This is the usual fast
/// way, with the steps of a round looked up in tables; a test compares it with
/// such a package. Only for files made on this phone: how long it takes depends
/// on the key, which a server would have to hide.
Uint8List aesCbc(Uint8List key, Uint8List iv, Uint8List data) {
  if (data.length % 16 != 0) throw ArgumentError('Not a whole number of blocks');
  final k = _expand(key), block = _words(iv);
  final from = ByteData.sublistView(data), result = Uint8List(data.length), to = ByteData.sublistView(result);
  for (var at = 0; at < data.length; at += 16) {
    for (var i = 0; i < 4; i++) {
      block[i] ^= from.getUint32(at + i * 4);
    }
    _encrypt(k, block);
    for (var i = 0; i < 4; i++) {
      to.setUint32(at + i * 4, block[i]);
    }
  }
  return result;
}

/// Encrypts data of any length with AES, mixed with the encrypted numbers from
/// [iv] on (CTR). Doing it again decrypts it. The same key and [iv] must never
/// be used for something else.
Uint8List aesCtr(Uint8List key, Uint8List iv, Uint8List data) {
  final k = _expand(key), counter = _words(iv), block = Uint32List(4);
  final from = ByteData.sublistView(data), result = Uint8List(data.length), to = ByteData.sublistView(result);
  for (var at = 0; at < data.length; at += 16) {
    block.setAll(0, counter);
    _encrypt(k, block);
    if (at + 16 <= data.length) {
      for (var i = 0; i < 4; i++) {
        to.setUint32(at + i * 4, from.getUint32(at + i * 4) ^ block[i]);
      }
    } else {
      for (var i = at; i < data.length; i++) {
        result[i] = data[i] ^ block[(i - at) ~/ 4] >> 24 - (i - at) % 4 * 8;
      }
    }
    for (var i = 3; i >= 0; i--) {
      counter[i]++;
      if (counter[i] != 0) break;
    }
  }
  return result;
}

Uint32List _words(Uint8List iv) {
  final bytes = ByteData.sublistView(iv);
  return Uint32List.fromList([for (var i = 0; i < 16; i += 4) bytes.getUint32(i)]);
}

/// Encrypts one block in its place, with the key for every round.
void _encrypt(Uint32List k, Uint32List block) {
  final s = _substitutes, t = _rounds, last = k.length - 4;
  var a = block[0] ^ k[0], b = block[1] ^ k[1], c = block[2] ^ k[2], d = block[3] ^ k[3];
  for (var i = 4; i < last; i += 4) {
    final na = t[a >> 24] ^ t[256 | b >> 16 & 255] ^ t[512 | c >> 8 & 255] ^ t[768 | d & 255] ^ k[i];
    final nb = t[b >> 24] ^ t[256 | c >> 16 & 255] ^ t[512 | d >> 8 & 255] ^ t[768 | a & 255] ^ k[i + 1];
    final nc = t[c >> 24] ^ t[256 | d >> 16 & 255] ^ t[512 | a >> 8 & 255] ^ t[768 | b & 255] ^ k[i + 2];
    d = t[d >> 24] ^ t[256 | a >> 16 & 255] ^ t[512 | b >> 8 & 255] ^ t[768 | c & 255] ^ k[i + 3];
    a = na;
    b = nb;
    c = nc;
  }
  block[0] = _pick(s, a, b, c, d) ^ k[last];
  block[1] = _pick(s, b, c, d, a) ^ k[last + 1];
  block[2] = _pick(s, c, d, a, b) ^ k[last + 2];
  block[3] = _pick(s, d, a, b, c) ^ k[last + 3];
}

int _pick(Uint8List s, int a, int b, int c, int d) =>
    s[a >> 24] << 24 | s[b >> 16 & 255] << 16 | s[c >> 8 & 255] << 8 | s[d & 255];

int _double(int byte) => (byte << 1 ^ ((byte & 0x80) == 0 ? 0 : 0x11B)) & 0xFF;

/// A key for every round.
Uint32List _expand(Uint8List key) {
  final length = key.length ~/ 4;
  if (key.length != 16 && key.length != 32) throw ArgumentError('An AES key has 16 or 32 bytes');
  final k = Uint32List(4 * (length + 7)), bytes = ByteData.sublistView(key), s = _substitutes;
  for (var i = 0; i < length; i++) {
    k[i] = bytes.getUint32(i * 4);
  }
  for (var i = length, round = 1; i < k.length; i++) {
    var word = k[i - 1];
    if (i % length == 0) {
      word = _pick(s, word << 8 & 0xFFFFFFFF, word << 8, word << 8, word >> 24) ^ round << 24;
      round = _double(round);
    } else if (length == 8 && i % 8 == 4) {
      word = _pick(s, word, word, word, word);
    }
    k[i] = k[i - length] ^ word;
  }
  return k;
}

/// The S-box: what each byte is replaced with.
final _substitutes = () {
  final s = Uint8List(256)..[0] = 0x63;
  int turn(int byte, int by) => (byte << by | byte >> 8 - by) & 0xFF;
  // q is always 1 / p.
  var p = 1, q = 1;
  do {
    p ^= _double(p);
    q ^= q << 1;
    q ^= q << 2;
    q ^= q << 4;
    q &= 0xFF;
    if ((q & 0x80) != 0) q ^= 0x09;
    s[p] = q ^ turn(q, 1) ^ turn(q, 2) ^ turn(q, 3) ^ turn(q, 4) ^ 0x63;
  } while (p != 1);
  return s;
}();

/// Replacing, moving and mixing one byte, for each of its four places.
final _rounds = () {
  final t = Uint32List(1024);
  for (var i = 0; i < 256; i++) {
    final one = _substitutes[i], two = _double(one);
    final word = two << 24 | one << 16 | one << 8 | (two ^ one);
    for (var n = 0; n < 4; n++) {
      t[n * 256 + i] = (word >> 8 * n | word << 32 - 8 * n) & 0xFFFFFFFF;
    }
  }
  return t;
}();
