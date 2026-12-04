import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'quit_password.dart';

/// Thrown when a scanned QR code is not a valid Aegis exam configuration.
class ExamConfigException implements Exception {
  ExamConfigException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// An exam configuration, delivered to students as a QR code.
///
/// QR content is `aegis:` followed by base64url-encoded JSON (padding optional):
///
/// ```json
/// {
///   "v": 1,
///   "name": "UTS Kalkulus",
///   "url": "https://lms.example.ac.id/mod/quiz/view.php?id=42",
///   "allowedHosts": ["lms.example.ac.id", "*.gstatic.com"],
///   "quitPassword": {"alg": "pbkdf2-sha256", "iter": 100000,
///                    "salt": "<base64url>", "hash": "<base64url>"}
/// }
/// ```
///
/// `allowedHosts` defaults to the host of `url`. `quitPassword` is required:
/// the exam can only be ended with the proctor's password.
class ExamConfig {
  ExamConfig({
    required this.raw,
    required this.name,
    required this.url,
    required this.allowedHosts,
    required this.quitPassword,
    required this.configKey,
  });

  static const scheme = 'aegis:';
  static const supportedVersion = 1;

  /// The QR content this config was parsed from; persisted so an exam
  /// session survives the app being killed.
  final String raw;
  final String name;
  final Uri url;
  final List<String> allowedHosts;
  final QuitPassword quitPassword;

  /// SHA-256 of the decoded configuration JSON. Sent in the user agent so an
  /// exam server can reject browsers that were not given this exact config.
  final String configKey;

  static ExamConfig parse(String raw) {
    final text = raw.trim();
    if (!text.toLowerCase().startsWith(scheme)) {
      throw ExamConfigException('QR ini bukan konfigurasi ujian Aegis.');
    }

    final String json;
    try {
      json = utf8.decode(
        base64Url.decode(base64Url.normalize(text.substring(scheme.length))),
      );
    } on FormatException {
      throw ExamConfigException(
        'Konfigurasi ujian rusak (bukan base64 yang valid).',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      throw ExamConfigException(
        'Konfigurasi ujian rusak (bukan JSON yang valid).',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw ExamConfigException('Konfigurasi ujian harus berupa objek JSON.');
    }

    final version = decoded['v'];
    if (version != supportedVersion) {
      throw ExamConfigException(
        'Versi konfigurasi tidak didukung ($version). Perbarui aplikasi Aegis.',
      );
    }

    final urlField = decoded['url'];
    final url = urlField is String ? Uri.tryParse(urlField) : null;
    if (url == null || url.scheme != 'https' || url.host.isEmpty) {
      throw ExamConfigException('URL ujian harus diawali https://.');
    }

    final hosts = decoded['allowedHosts'];
    final allowedHosts = hosts == null
        ? [url.host]
        : (hosts is List && hosts.every((h) => h is String && h.isNotEmpty))
        ? hosts.cast<String>().map((h) => h.toLowerCase()).toList()
        : throw ExamConfigException(
            'allowedHosts harus berupa daftar nama host.',
          );

    final quitPassword = QuitPassword.fromJson(decoded['quitPassword']);
    if (quitPassword == null) {
      throw ExamConfigException(
        'QR ujian tidak memiliki quit password yang valid. '
        'Minta dosen membuat ulang QR.',
      );
    }

    final name = decoded['name'];
    return ExamConfig(
      raw: text,
      name: name is String && name.trim().isNotEmpty ? name.trim() : url.host,
      url: url,
      allowedHosts: allowedHosts,
      quitPassword: quitPassword,
      configKey: sha256.convert(utf8.encode(json)).toString(),
    );
  }

  /// Builds the QR content for a configuration. Used by the proctor tool.
  static String encode({
    required String name,
    required String url,
    required String quitPassword,
    List<String>? allowedHosts,
    int iterations = QuitPassword.defaultIterations,
  }) {
    if (quitPassword.length < QuitPassword.minLength) {
      throw ExamConfigException(
        'Quit password minimal ${QuitPassword.minLength} karakter.',
      );
    }
    final json = jsonEncode({
      'v': supportedVersion,
      'name': name,
      'url': url,
      'allowedHosts': ?allowedHosts,
      'quitPassword': QuitPassword.create(
        quitPassword,
        iterations: iterations,
      ).toJson(),
    });
    return scheme + base64Url.encode(utf8.encode(json)).replaceAll('=', '');
  }

  Future<bool> checkQuitPassword(String password) =>
      quitPassword.verify(password);

  /// Whether the webview may navigate to [uri]. Hosts match exactly, or by
  /// suffix when written as `*.example.com` (which also matches example.com).
  bool allows(Uri uri) {
    if (uri.scheme == 'about' || uri.scheme == 'data' || uri.scheme == 'blob') {
      return true;
    }
    if (uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    for (final pattern in allowedHosts) {
      if (pattern.startsWith('*.')) {
        final base = pattern.substring(2);
        if (host == base || host.endsWith('.$base')) return true;
      } else if (host == pattern) {
        return true;
      }
    }
    return false;
  }
}
