import 'dart:convert';

import 'package:aegis/models/exam_config.dart';
import 'package:aegis/models/quit_password.dart';
import 'package:flutter_test/flutter_test.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// A valid quit password (minimum iterations, to keep tests fast).
final _password = QuitPassword.create(
  'rahasia-dosen',
  iterations: QuitPassword.minIterations,
).toJson();

String _qr(Map<String, Object?> json) =>
    'aegis:${base64Url.encode(utf8.encode(jsonEncode(json)))}';

Map<String, Object?> _valid([Map<String, Object?> overrides = const {}]) => {
  'v': 1,
  'url': 'https://exam.test/start',
  'quitPassword': _password,
  ...overrides,
};

void main() {
  group('QuitPassword', () {
    // RFC 7914 section 11 test vectors (first 32 bytes of the derived key).
    test('pbkdf2 matches RFC 7914 vectors', () {
      expect(
        _hex(QuitPassword.pbkdf2('passwd', utf8.encode('salt'), 1)),
        '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc',
      );
      expect(
        _hex(QuitPassword.pbkdf2('Password', utf8.encode('NaCl'), 80000)),
        '4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56',
      );
    });

    test('verifies only the right password', () async {
      final pw = QuitPassword.fromJson(_password)!;
      expect(await pw.verify('rahasia-dosen'), isTrue);
      expect(await pw.verify('rahasia-dosen '), isFalse);
      expect(await pw.verify(''), isFalse);
    });

    test('uses a fresh salt each time', () {
      final a = QuitPassword.create('sama-saja', iterations: 10000);
      final b = QuitPassword.create('sama-saja', iterations: 10000);
      expect(a.salt, isNot(b.salt));
      expect(a.hash, isNot(b.hash));
    });

    for (final (label, json) in [
      ('missing', null),
      ('plain SHA-256 string', 'ab' * 32),
      ('wrong algorithm', {..._password, 'alg': 'sha256'}),
      ('too few iterations', {..._password, 'iter': 1000}),
      ('too many iterations', {..._password, 'iter': 100000000}),
      ('short salt', {..._password, 'salt': 'AAAA'}),
      ('short hash', {..._password, 'hash': 'AAAA'}),
    ]) {
      test('rejects $label', () {
        expect(QuitPassword.fromJson(json), isNull);
      });
    }
  });

  group('ExamConfig.parse', () {
    test('round-trips encode()', () async {
      final config = ExamConfig.parse(
        ExamConfig.encode(
          name: 'UTS',
          url: 'https://lms.example.ac.id/quiz?id=1',
          allowedHosts: ['lms.example.ac.id', '*.gstatic.com'],
          quitPassword: 'rahasia-dosen',
          iterations: QuitPassword.minIterations,
        ),
      );
      expect(config.name, 'UTS');
      expect(config.url.host, 'lms.example.ac.id');
      expect(config.allowedHosts, ['lms.example.ac.id', '*.gstatic.com']);
      expect(await config.checkQuitPassword('rahasia-dosen'), isTrue);
      expect(await config.checkQuitPassword('salah'), isFalse);
      expect(config.configKey, hasLength(64));
      expect(ExamConfig.parse(config.raw).configKey, config.configKey);
    });

    test('encode() refuses short or missing quit passwords', () {
      for (final pw in ['', 'pendek7']) {
        expect(
          () => ExamConfig.encode(
            name: 'x',
            url: 'https://a.test',
            quitPassword: pw,
          ),
          throwsA(isA<ExamConfigException>()),
        );
      }
    });

    test('defaults allowedHosts to the exam host and name to the host', () {
      final config = ExamConfig.parse(_qr(_valid()));
      expect(config.allowedHosts, ['exam.test']);
      expect(config.name, 'exam.test');
    });

    test('maxViolations defaults to 3; 0 means no limit', () {
      final byDefault = ExamConfig.parse(_qr(_valid()));
      expect(byDefault.maxViolations, ExamConfig.defaultMaxViolations);
      expect(byDefault.stopsAt(2), isFalse);
      expect(byDefault.stopsAt(3), isTrue);

      final none = ExamConfig.parse(_qr(_valid({'maxViolations': 0})));
      expect(none.stopsAt(1000), isFalse);

      final one = ExamConfig.parse(
        ExamConfig.encode(
          name: 'x',
          url: 'https://a.test',
          quitPassword: 'rahasia-dosen',
          iterations: QuitPassword.minIterations,
          maxViolations: 1,
        ),
      );
      expect(one.stopsAt(1), isTrue);
    });

    test('accepts unpadded base64 and surrounding whitespace', () {
      final payload = _qr(_valid()).replaceAll('=', '');
      expect(ExamConfig.parse('  $payload\n').url.host, 'exam.test');
    });

    test('different configs give different config keys', () {
      final a = ExamConfig.parse(_qr(_valid({'url': 'https://exam.test/a'})));
      final b = ExamConfig.parse(_qr(_valid({'url': 'https://exam.test/b'})));
      expect(a.configKey, isNot(b.configKey));
    });

    for (final (label, raw) in [
      ('non-Aegis QR', 'https://example.com'),
      ('bad base64', 'aegis:!!!'),
      ('bad JSON', 'aegis:${base64Url.encode(utf8.encode('{nope'))}'),
      ('JSON array', 'aegis:${base64Url.encode(utf8.encode('[]'))}'),
      ('unknown version', _qr(_valid({'v': 2}))),
      ('http URL', _qr(_valid({'url': 'http://exam.test'}))),
      ('missing URL', _qr(_valid({'url': null}))),
      ('non-string URL', _qr(_valid({'url': 42}))),
      ('bad hosts', _qr(_valid({'allowedHosts': 'exam.test'}))),
      ('no quit password', _qr(_valid({'quitPassword': null}))),
      ('old SHA-256 quit password', _qr(_valid({'quitPassword': 'ab' * 32}))),
      ('negative maxViolations', _qr(_valid({'maxViolations': -1}))),
      ('fractional maxViolations', _qr(_valid({'maxViolations': 2.5}))),
      ('text maxViolations', _qr(_valid({'maxViolations': '3'}))),
      ('huge maxViolations', _qr(_valid({'maxViolations': 100}))),
    ]) {
      test('rejects $label', () {
        expect(
          () => ExamConfig.parse(raw),
          throwsA(isA<ExamConfigException>()),
        );
      });
    }
  });

  group('ExamConfig.allows', () {
    final config = ExamConfig.parse(
      _qr(
        _valid({
          'url': 'https://lms.example.ac.id/',
          'allowedHosts': ['lms.example.ac.id', '*.gstatic.com'],
        }),
      ),
    );

    test('allows listed hosts and wildcard subdomains', () {
      expect(config.allows(Uri.parse('https://lms.example.ac.id/x')), isTrue);
      expect(config.allows(Uri.parse('https://LMS.example.ac.id/x')), isTrue);
      expect(config.allows(Uri.parse('https://fonts.gstatic.com/a')), isTrue);
      expect(config.allows(Uri.parse('https://gstatic.com/a')), isTrue);
      expect(config.allows(Uri.parse('about:blank')), isTrue);
    });

    test('blocks other hosts, look-alikes and plain http', () {
      expect(config.allows(Uri.parse('https://google.com')), isFalse);
      expect(config.allows(Uri.parse('https://evilgstatic.com')), isFalse);
      expect(
        config.allows(Uri.parse('https://lms.example.ac.id.evil.com')),
        isFalse,
      );
      expect(config.allows(Uri.parse('http://lms.example.ac.id/')), isFalse);
      expect(config.allows(Uri.parse('intent://scan#Intent;end')), isFalse);
    });
  });
}
