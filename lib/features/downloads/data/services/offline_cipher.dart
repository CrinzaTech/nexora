import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/api.dart' show KeyParameter;

/// AES-256 in counter mode, addressable by byte offset.
///
/// Counter mode because a video player seeks: any range of the file can be
/// decrypted on its own, and an interrupted download can carry on from the
/// byte it stopped at. The same call encrypts and decrypts.
///
/// [nonce] must be unique per file — every file shares the one device key.
class OfflineCipher {
  static const int keyLength = 32;
  static const int nonceLength = 8;

  final AESEngine _aes = AESEngine();
  final Uint8List _counter = Uint8List(16);
  final Uint8List _keystream = Uint8List(16);

  OfflineCipher(Uint8List key, Uint8List nonce)
    : assert(key.length == keyLength),
      assert(nonce.length == nonceLength) {
    _aes.init(true, KeyParameter(key));
    _counter.setRange(0, nonceLength, nonce);
  }

  static Uint8List randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  /// Transforms [data] in place. [offset] is where its first byte sits in
  /// the file.
  void apply(Uint8List data, int offset) {
    var block = offset ~/ 16;
    var skip = offset % 16;
    var i = 0;
    while (i < data.length) {
      var n = block++;
      for (var b = 15; b >= nonceLength; b--) {
        _counter[b] = n & 0xff;
        n >>= 8;
      }
      _aes.processBlock(_counter, 0, _keystream, 0);
      for (; skip < 16 && i < data.length; skip++, i++) {
        data[i] ^= _keystream[skip];
      }
      skip = 0;
    }
  }
}
