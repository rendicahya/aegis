import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Decrypts the exam web app's QR codes, so that students can't
/// read where Aegis takes the questions from.
///
/// The QR text is `AEGIS2:` + base32 (RFC 4648, no padding) of: the sender's
/// one-time P-256 public key, compressed (33 bytes) | IV (12) | AES-256-GCM
/// ciphertext with its 16-byte tag. The AES key is HKDF-SHA256 (salt
/// `aegis-qr`, info `v2`) of the ECDH secret between that one-time key and
/// Aegis's key pair. The web app has the public key; the private key is given to
/// the build (see README) and never committed.
class QrCrypto {
  static const scheme = 'AEGIS2:';
  static const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  static Uint8List fromBase32(String text) {
    final out = <int>[];
    var bits = 0;
    var value = 0;
    for (final ch in text.split('')) {
      final v = _alphabet.indexOf(ch);
      if (v < 0) throw const FormatException('Not base32');
      value = ((value << 5) | v) & 0xffff;
      bits += 5;
      if (bits >= 8) {
        out.add((value >> (bits - 8)) & 0xff);
        bits -= 8;
      }
    }
    return Uint8List.fromList(out);
  }

  static BigInt _toBigInt(List<int> bytes) =>
      bytes.fold(BigInt.zero, (n, b) => (n << 8) | BigInt.from(b));

  static Uint8List _toBytes(BigInt n, int length) {
    final out = Uint8List(length);
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (n & BigInt.from(0xff)).toInt();
      n = n >> 8;
    }
    return out;
  }

  /// The JSON object in [text]. [privateKey] is the 32-byte private scalar as
  /// base64url. Throws [FormatException] when the text can't be decrypted.
  static Map<String, dynamic> decrypt(String text, String privateKey) {
    final Uint8List bytes;
    try {
      bytes = fromBase32(text.substring(scheme.length));
    } on FormatException {
      throw const FormatException('QR rusak.');
    }
    if (bytes.length < 33 + 12 + 16) throw const FormatException('QR rusak.');
    try {
      final domain = ECDomainParameters('secp256r1');
      final d = _toBigInt(base64Url.decode(base64Url.normalize(privateKey)));
      final point = domain.curve.decodePoint(bytes.sublist(0, 33));
      final agreement = ECDHBasicAgreement()..init(ECPrivateKey(d, domain));
      final shared = _toBytes(
        agreement.calculateAgreement(ECPublicKey(point, domain)),
        32,
      );
      final hkdf = HKDFKeyDerivator(SHA256Digest())
        ..init(
          HkdfParameters(
            shared,
            32,
            Uint8List.fromList(utf8.encode('aegis-qr')),
            Uint8List.fromList(utf8.encode('v2')),
          ),
        );
      final key = Uint8List(32);
      hkdf.deriveKey(null, 0, key, 0);
      final gcm = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters(
            KeyParameter(key),
            128,
            bytes.sublist(33, 45),
            Uint8List(0),
          ),
        );
      final plain = gcm.process(bytes.sublist(45));
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('QR rusak.');
      }
      return decoded;
    } on FormatException {
      rethrow;
    } catch (_) {
      // A wrong key, a changed code or a code made for another app.
      throw const FormatException('QR tidak bisa dibuka oleh Aegis ini.');
    }
  }
}
