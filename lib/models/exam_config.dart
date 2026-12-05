import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'qr_crypto.dart';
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
///                    "salt": "<base64url>", "hash": "<base64url>"},
///   "maxViolations": 3
/// }
/// ```
///
/// `allowedHosts` defaults to the host of `url`. `quitPassword` is required:
/// the exam can only be ended with the proctor's password. `maxViolations`
/// (default [defaultMaxViolations], 0 = no limit) is the violation at which
/// the exam is stopped for good; see [maxViolations].
///
/// Exams from the exam web app come as `AEGIS2:` codes, encrypted (see [QrCrypto]) so
/// students can't read where the questions come from:
/// `{"v": 2, "u": "<exam page>", "p": [iterations, "<salt>", "<hash>"], ...}`
/// with optional `"m": 3`, `"k": "<exam key>"` and `"d": "<email domain>"`;
/// `p` is the quit password, `m` the `maxViolations` as above, `k` the
/// [examKey] and `d` the [emailDomains].
/// For those the student signs in with Google first ([signIn]), and the exam
/// page learns who they are.
class ExamConfig {
  ExamConfig({
    required this.raw,
    required this.name,
    required this.url,
    required this.allowedHosts,
    required this.quitPassword,
    required this.configKey,
    this.signIn = false,
    this.maxViolations = defaultMaxViolations,
    this.examKey,
    this.emailDomains = const [],
  });

  /// The exam's own secret from an encrypted code (`k`), handed to the exam
  /// page, whose server only lets a student start the exam with it. It is
  /// only in the encrypted QR, so a leaked exam address alone can't be opened
  /// in an ordinary browser.
  final String? examKey;

  static final _examKeyPattern = RegExp(r'^[A-Za-z0-9_-]{16,128}$');

  /// The accounts that may take an encrypted exam (`d`, one entry or a list),
  /// lower case: an email domain such as `kampus.ac.id`, or a whole address
  /// such as the teacher's own, to try the exam; empty for any account. The
  /// exam's server enforces this too; Aegis checks at sign-in so a student
  /// who picked the wrong account can pick again before the phone is locked.
  final List<String> emailDomains;

  static final _domainPattern = RegExp(
    r'^([a-z0-9._%+-]+@)?[a-z0-9-]+(\.[a-z0-9-]+)+$',
  );

  static List<String> _parseEmailDomains(Object? value) {
    if (value == null) return const [];
    final list = value is String ? [value] : value;
    if (list is List &&
        list.isNotEmpty &&
        list.every(
          (d) => d is String && _domainPattern.hasMatch(d.toLowerCase()),
        )) {
      return [for (final d in list) (d as String).toLowerCase()];
    }
    throw ExamConfigException('Domain email di QR tidak valid.');
  }

  /// Whether a student signed in as [email] may take this exam.
  bool allowsEmail(String email) {
    if (emailDomains.isEmpty) return true;
    final lower = email.trim().toLowerCase();
    return emailDomains.any(
      (d) => d.contains('@') ? lower == d : lower.endsWith('@$d'),
    );
  }

  static const scheme = 'aegis:';
  static const supportedVersion = 1;

  static const defaultMaxViolations = 3;
  static const maxMaxViolations = 99;

  /// The violation at which the exam is stopped: the exam page is closed for
  /// good and the phone stays locked until the proctor's quit password ends
  /// the session. Earlier violations can be resumed with the password. 0 means
  /// no limit.
  final int maxViolations;

  /// Whether [violationCount] violations stop the exam.
  bool stopsAt(int violationCount) =>
      maxViolations > 0 && violationCount >= maxViolations;

  static int _parseMaxViolations(Object? value) {
    if (value == null) return defaultMaxViolations;
    if (value is int && value >= 0 && value <= maxMaxViolations) return value;
    throw ExamConfigException(
      'Batas pelanggaran harus bilangan bulat 0–$maxMaxViolations.',
    );
  }

  /// The private key for encrypted exam codes, given to the build with
  /// `--dart-define-from-file=secrets.json` (see README).
  static const qrPrivateKey = String.fromEnvironment('AEGIS_QR_PRIVATE_KEY');

  /// Whether the student signs in with Google before the exam (an encrypted exam code).
  final bool signIn;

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

  static ExamConfig parse(String raw, {String privateKey = qrPrivateKey}) {
    final text = raw.trim();
    if (text.startsWith(QrCrypto.scheme)) {
      return _parseEncrypted(text, privateKey);
    }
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
      maxViolations: _parseMaxViolations(decoded['maxViolations']),
    );
  }

  static ExamConfig _parseEncrypted(String text, String privateKey) {
    if (privateKey.isEmpty) {
      throw ExamConfigException(
        'Aegis ini dibangun tanpa kunci QR, jadi tidak bisa membuka QR '
        'ujian ini.',
      );
    }
    final Map<String, dynamic> data;
    try {
      data = QrCrypto.decrypt(text, privateKey);
    } on FormatException catch (e) {
      throw ExamConfigException(e.message);
    }
    return fromEncryptedPayload(text, data);
  }

  /// The config in a decrypted `AEGIS2:` code [text], whose content is [data].
  static ExamConfig fromEncryptedPayload(
    String text,
    Map<String, dynamic> data,
  ) {
    if (data['v'] != 2) {
      throw ExamConfigException(
        'Versi QR tidak didukung (${data['v']}). Perbarui aplikasi Aegis.',
      );
    }
    final u = data['u'];
    final url = u is String ? Uri.tryParse(u) : null;
    if (url == null || url.scheme != 'https' || url.host.isEmpty) {
      throw ExamConfigException('Alamat ujian di QR tidak valid.');
    }
    final p = data['p'];
    final quitPassword = p is List && p.length == 3
        ? QuitPassword.fromJson({
            'alg': QuitPassword.algorithm,
            'iter': p[0],
            'salt': p[1],
            'hash': p[2],
          })
        : null;
    if (quitPassword == null) {
      throw ExamConfigException(
        'QR ujian tidak memiliki quit password yang valid. '
        'Minta dosen membuat ulang QR.',
      );
    }
    final k = data['k'];
    if (k != null && (k is! String || !_examKeyPattern.hasMatch(k))) {
      throw ExamConfigException('Kunci ujian di QR tidak valid.');
    }
    return ExamConfig(
      raw: text,
      name: 'Ujian',
      examKey: k as String?,
      emailDomains: _parseEmailDomains(data['d']),
      url: url,
      allowedHosts: [url.host.toLowerCase()],
      quitPassword: quitPassword,
      configKey: sha256.convert(utf8.encode(jsonEncode(data))).toString(),
      signIn: true,
      maxViolations: _parseMaxViolations(data['m']),
    );
  }

  /// Builds the QR content for a configuration. Used by the proctor tool.
  static String encode({
    required String name,
    required String url,
    required String quitPassword,
    List<String>? allowedHosts,
    int iterations = QuitPassword.defaultIterations,
    int maxViolations = defaultMaxViolations,
  }) {
    _parseMaxViolations(maxViolations);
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
      'maxViolations': maxViolations,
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
