import 'package:aegis/models/exam_config.dart';
import 'package:aegis/models/qr_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

// A key pair for the tests only. The real private key is in secrets.json,
// which is never committed. The code below was made by the exam web app
// (src/lib/qrcrypt.js) with this key pair's public key.
const testPrivateKey = 'MfBXphHnIk1Rxhvex9VPPEYjt666lvOZDGvJ1I032L4';
// Bytes 1 to 32: a valid key that didn't make the code.
const otherPrivateKey = 'AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA';
const examCode =
    'AEGIS2:AM3FWOJBS2Q2UGY5L432LIIZ3LPQPUTD5VOZJ54OUXVPX3WFPBQ6GADSCG7G5SWAOLFGTVVHP2WM7AUH7GCQ4ZSWKHUQXUSVFJTOIOUNMEEVWPLSJ4H36YLKVRGEQC53NRSTPKFUOOGLWDC2QHJTPMVPRY7WHYV6KIPR7VIIPAL7AD3UO7L6UXZ456GS5B6OYZMNPHJOGXZLQTSLETFJMSCO5ZTMYEV7XSX5OBRGGIMQAQTUXLJ2S57WK2VL5RR4S4W4I5L3TFTXJIF6UVQAT3O5RLAM374SIYSVC62ZOQ2FZ4MQJS2TY2A';

void main() {
  test('decrypts a code made by the web app', () {
    final data = QrCrypto.decrypt(examCode, testPrivateKey);
    expect(data['v'], 2);
    expect(data['u'], 'https://example.org/exam.html#abc123');
    expect(data['p'], [
      10000,
      'AAAAAAAAAAAAAAAAAAAAAA',
      'YN0u_PCn7g-G_oR1Qzj-FzOitr92SuFhCzgFEOAKIWY',
    ]);
  });

  test('an encrypted exam needs sign-in and keeps the quit password', () async {
    final config = ExamConfig.parse(examCode, privateKey: testPrivateKey);
    expect(config.signIn, isTrue);
    // The code has no `m`, so the default violation limit applies.
    expect(config.maxViolations, ExamConfig.defaultMaxViolations);
    expect(config.raw, examCode);
    expect(config.url.fragment, 'abc123');
    expect(config.allowedHosts, ['example.org']);
    expect(config.allows(Uri.parse('https://example.org/x')), isTrue);
    expect(config.allows(Uri.parse('https://evil.example/x')), isFalse);
    expect(await config.checkQuitPassword('rahasia123'), isTrue);
    expect(await config.checkQuitPassword('salah12345'), isFalse);
  });

  group('exam key (k)', () {
    final payload = QrCrypto.decrypt(examCode, testPrivateKey);
    ExamConfig withKey(Object? k) =>
        ExamConfig.fromEncryptedPayload(examCode, {...payload, 'k': k});

    test('is optional', () {
      expect(
        ExamConfig.parse(examCode, privateKey: testPrivateKey).examKey,
        isNull,
      );
    });

    test('is kept when valid', () {
      expect(
        withKey('Zm9vYmFyLWtleS0xMjM0NQ').examKey,
        'Zm9vYmFyLWtleS0xMjM0NQ',
      );
    });

    for (final k in [42, '', 'short', 'has spaces in it !!', 'x' * 129]) {
      test('rejects ${k.toString().length > 20 ? 'long key' : '"$k"'}', () {
        expect(() => withKey(k), throwsA(isA<ExamConfigException>()));
      });
    }
  });

  group('email domains (d)', () {
    final payload = QrCrypto.decrypt(examCode, testPrivateKey);
    ExamConfig withDomains(Object? d) =>
        ExamConfig.fromEncryptedPayload(examCode, {...payload, 'd': d});

    test('without d, any account may take the exam', () {
      final config = ExamConfig.parse(examCode, privateKey: testPrivateKey);
      expect(config.emailDomains, isEmpty);
      expect(config.allowsEmail('someone@gmail.com'), isTrue);
    });

    test('one domain', () {
      final config = withDomains('Student.Example.ac.id');
      expect(config.emailDomains, ['student.example.ac.id']);
      expect(config.allowsEmail('Budi@student.example.ac.id'), isTrue);
      expect(config.allowsEmail('budi@example.ac.id'), isFalse);
      expect(config.allowsEmail('budi@gmail.com'), isFalse);
      expect(config.allowsEmail('budi@evilstudent.example.ac.id'), isFalse);
      expect(
        config.allowsEmail('budi@student.example.ac.id.evil.com'),
        isFalse,
      );
    });

    test('a list of domains', () {
      final config = withDomains(['a.example', 'b.example']);
      expect(config.allowsEmail('x@a.example'), isTrue);
      expect(config.allowsEmail('x@b.example'), isTrue);
      expect(config.allowsEmail('x@c.example'), isFalse);
    });

    test('a whole address lets only that account in', () {
      final config = withDomains([
        'student.example.ac.id',
        'Dosen@Example.ac.id',
      ]);
      expect(config.allowsEmail('dosen@example.ac.id'), isTrue);
      expect(config.allowsEmail('lain@example.ac.id'), isFalse);
      expect(config.allowsEmail('x.dosen@example.ac.id'), isFalse);
      expect(config.allowsEmail('budi@student.example.ac.id'), isTrue);
    });

    for (final d in [42, '', 'localhost', '@a.example', 'a b.example', []]) {
      test('rejects ${d is String ? '"$d"' : d}', () {
        expect(() => withDomains(d), throwsA(isA<ExamConfigException>()));
      });
    }
  });

  test('a changed code or another key is refused', () {
    final changed =
        '${examCode.substring(0, 60)}${examCode[60] == 'A' ? 'B' : 'A'}${examCode.substring(61)}';
    expect(
      () => ExamConfig.parse(changed, privateKey: testPrivateKey),
      throwsA(isA<ExamConfigException>()),
    );
    expect(
      () => ExamConfig.parse(examCode, privateKey: otherPrivateKey),
      throwsA(isA<ExamConfigException>()),
    );
    expect(
      () => ExamConfig.parse(examCode, privateKey: ''),
      throwsA(isA<ExamConfigException>()),
    );
  });
}
