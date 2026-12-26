import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Makes a key of 32 bytes from a password: PBKDF2 with HMAC-SHA-256. It hashes
/// [rounds] times, so that trying many passwords takes long.
///
/// The crypto package makes new objects in every round, which takes many times
/// longer. This only keeps a few lists; a test compares it with known results.
Uint8List passwordKey(Uint8List password, Uint8List salt, int rounds) {
  final word = Uint8List(64)..setAll(0, password.length > 64 ? sha256.convert(password).bytes : password);
  final inner = _start(word, 0x36), outer = _start(word, 0x5C);

  // The first round hashes the salt, and every other the result before it.
  final last = Uint32List(8), result = Uint32List(8);
  final first = ByteData.sublistView(Uint8List.fromList(Hmac(sha256, word).convert([...salt, 0, 0, 0, 1]).bytes));
  for (var i = 0; i < 8; i++) {
    result[i] = last[i] = first.getUint32(i * 4);
  }

  // After the 32 bytes of the last result: a one, and the length in bits.
  final block = Uint32List(64)
    ..[8] = 0x80000000
    ..[15] = (64 + 32) * 8;
  for (var round = 1; round < rounds; round++) {
    block.setRange(0, 8, last);
    _mix(inner, block, last);
    block.setRange(0, 8, last);
    _mix(outer, block, last);
    for (var i = 0; i < 8; i++) {
      result[i] ^= last[i];
    }
  }

  final key = ByteData(32);
  for (var i = 0; i < 8; i++) {
    key.setUint32(i * 4, result[i]);
  }
  return key.buffer.asUint8List();
}

/// SHA-256 after the first block of an HMAC, which is the same in every round.
Uint32List _start(Uint8List word, int pad) {
  final block = Uint32List(64), state = Uint32List(8);
  for (var i = 0; i < 64; i++) {
    block[i ~/ 4] = block[i ~/ 4] << 8 | word[i] ^ pad;
  }
  _mix(_initial, block, state);
  return state;
}

/// One block of SHA-256: [state] and the first 16 words of [w] make [out].
/// Bits above the 32nd may be wrong on the way; they are cut off in the end.
void _mix(Uint32List state, Uint32List w, Uint32List out) {
  for (var i = 16; i < 64; i++) {
    final x = w[i - 15], y = w[i - 2];
    w[i] = w[i - 16] +
        w[i - 7] +
        ((x >> 7 | x << 25) ^ (x >> 18 | x << 14) ^ x >> 3) +
        ((y >> 17 | y << 15) ^ (y >> 19 | y << 13) ^ y >> 10);
  }
  var a = state[0], b = state[1], c = state[2], d = state[3];
  var e = state[4], f = state[5], g = state[6], h = state[7];
  for (var i = 0; i < 64; i++) {
    final one = h +
        ((e >> 6 | e << 26) ^ (e >> 11 | e << 21) ^ (e >> 25 | e << 7)) +
        (g ^ e & (f ^ g)) +
        _constants[i] +
        w[i];
    final two = ((a >> 2 | a << 30) ^ (a >> 13 | a << 19) ^ (a >> 22 | a << 10)) + (a & b | c & (a | b));
    h = g;
    g = f;
    f = e;
    e = (d + one) & 0xFFFFFFFF;
    d = c;
    c = b;
    b = a;
    a = (one + two) & 0xFFFFFFFF;
  }
  out[0] = state[0] + a;
  out[1] = state[1] + b;
  out[2] = state[2] + c;
  out[3] = state[3] + d;
  out[4] = state[4] + e;
  out[5] = state[5] + f;
  out[6] = state[6] + g;
  out[7] = state[7] + h;
}

final _initial = Uint32List.fromList(const [
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19, //
]);

final _constants = Uint32List.fromList(const [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, //
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);
