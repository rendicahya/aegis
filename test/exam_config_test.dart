import 'dart:convert';

import 'package:aegis/models/exam_config.dart';
import 'package:flutter_test/flutter_test.dart';

String _qr(Map<String, Object?> json) =>
    'aegis:${base64Url.encode(utf8.encode(jsonEncode(json)))}';

void main() {
  group('ExamConfig.parse', () {
    test('round-trips encode()', () {
      final config = ExamConfig.parse(
        ExamConfig.encode(
          name: 'UTS',
          url: 'https://lms.example.ac.id/quiz?id=1',
          allowedHosts: ['lms.example.ac.id', '*.gstatic.com'],
          quitPassword: 'rahasia',
        ),
      );
      expect(config.name, 'UTS');
      expect(config.url.host, 'lms.example.ac.id');
      expect(config.allowedHosts, ['lms.example.ac.id', '*.gstatic.com']);
      expect(config.checkQuitPassword('rahasia'), isTrue);
      expect(config.checkQuitPassword('salah'), isFalse);
      expect(config.configKey, hasLength(64));
    });

    test('defaults allowedHosts to the exam host and name to the host', () {
      final config = ExamConfig.parse(
        _qr({'v': 1, 'url': 'https://exam.test/start'}),
      );
      expect(config.allowedHosts, ['exam.test']);
      expect(config.name, 'exam.test');
      expect(config.hasQuitPassword, isFalse);
      expect(config.checkQuitPassword(''), isTrue);
    });

    test('accepts unpadded base64 and surrounding whitespace', () {
      final payload = _qr({'v': 1, 'url': 'https://exam.test/'})
          .replaceAll('=', '');
      expect(ExamConfig.parse('  $payload\n').url.host, 'exam.test');
    });

    test('different configs give different config keys', () {
      final a = ExamConfig.parse(_qr({'v': 1, 'url': 'https://exam.test/a'}));
      final b = ExamConfig.parse(_qr({'v': 1, 'url': 'https://exam.test/b'}));
      expect(a.configKey, isNot(b.configKey));
    });

    for (final (label, raw) in [
      ('non-Aegis QR', 'https://example.com'),
      ('bad base64', 'aegis:!!!'),
      ('bad JSON', 'aegis:${base64Url.encode(utf8.encode('{nope'))}'),
      ('JSON array', 'aegis:${base64Url.encode(utf8.encode('[]'))}'),
      ('unknown version', _qr({'v': 2, 'url': 'https://exam.test'})),
      ('http URL', _qr({'v': 1, 'url': 'http://exam.test'})),
      ('missing URL', _qr({'v': 1})),
      (
        'bad hosts',
        _qr({'v': 1, 'url': 'https://exam.test', 'allowedHosts': 'exam.test'}),
      ),
      (
        'bad hash',
        _qr({'v': 1, 'url': 'https://exam.test', 'quitPasswordHash': 'abc'}),
      ),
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
      _qr({
        'v': 1,
        'url': 'https://lms.example.ac.id/',
        'allowedHosts': ['lms.example.ac.id', '*.gstatic.com'],
      }),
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
