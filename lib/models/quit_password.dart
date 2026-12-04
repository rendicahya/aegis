import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The proctor's quit password, stored in the QR as a salted PBKDF2-SHA256
/// hash.
///
/// The QR is shown to every student, so anyone can read this hash. A slow,
/// salted hash plus a minimum password length makes guessing it offline
/// impractical; a plain SHA-256 of a short password would fall in seconds.
class QuitPassword {
  QuitPassword({
    required this.iterations,
    required this.salt,
    required this.hash,
  });

  static const algorithm = 'pbkdf2-sha256';
  static const defaultIterations = 100000;
  static const minIterations = 10000;
  // Upper bound so a crafted QR cannot freeze the phone for minutes.
  static const maxIterations = 1000000;
  static const minLength = 8;

  final int iterations;
  final Uint8List salt;
  final Uint8List hash;

  /// Hashes [password] with a fresh random salt. Used by the proctor tool.
  factory QuitPassword.create(
    String password, {
    int iterations = defaultIterations,
  }) {
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List.generate(16, (_) => random.nextInt(256)),
    );
    return QuitPassword(
      iterations: iterations,
      salt: salt,
      hash: pbkdf2(password, salt, iterations),
    );
  }

  /// Parses the `quitPassword` object of a config. Returns null if invalid.
  static QuitPassword? fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['alg'] != algorithm) return null;
    final iter = json['iter'];
    final salt = json['salt'];
    final hash = json['hash'];
    if (iter is! int || iter < minIterations || iter > maxIterations) {
      return null;
    }
    if (salt is! String || hash is! String) return null;
    try {
      final saltBytes = base64Url.decode(base64Url.normalize(salt));
      final hashBytes = base64Url.decode(base64Url.normalize(hash));
      if (saltBytes.length < 16 || hashBytes.length != 32) return null;
      return QuitPassword(iterations: iter, salt: saltBytes, hash: hashBytes);
    } on FormatException {
      return null;
    }
  }

  Map<String, Object> toJson() => {
    'alg': algorithm,
    'iter': iterations,
    'salt': base64Url.encode(salt).replaceAll('=', ''),
    'hash': base64Url.encode(hash).replaceAll('=', ''),
  };

  /// Checks [password] on a background isolate so the UI stays responsive.
  Future<bool> verify(String password) {
    final iterations = this.iterations;
    final salt = this.salt;
    final expected = hash;
    return Isolate.run(
      () => _constantTimeEquals(pbkdf2(password, salt, iterations), expected),
    );
  }

  /// PBKDF2-HMAC-SHA256 (RFC 8018) producing one 32-byte block.
  static Uint8List pbkdf2(String password, List<int> salt, int iterations) {
    final hmac = Hmac(sha256, utf8.encode(password));
    var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
    final out = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= u[j];
      }
    }
    return out;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
