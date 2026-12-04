// Generates the QR content for an Aegis exam.
//
//   dart run tool/make_qr.dart --name "UTS Kalkulus" \
//     --url https://lms.example.ac.id/mod/quiz/view.php?id=42 \
//     --hosts lms.example.ac.id,*.gstatic.com --password "kuda-lari-2026"
//
// Paste the printed `aegis:...` text into any QR code generator and show the
// resulting QR to students. Give the quit password only to proctors.
import 'dart:io';

import 'package:aegis/models/exam_config.dart';
import 'package:aegis/models/quit_password.dart';

Future<void> main(List<String> args) async {
  final options = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--') || i + 1 >= args.length) {
      _usage('Argumen tidak dikenal: $arg');
    }
    options[arg.substring(2)] = args[++i];
  }

  final url = options['url'] ?? _usage('--url wajib diisi.');
  final password = options['password'] ?? _usage('--password wajib diisi.');

  final limitOption = options['max-violations'];
  final maxViolations = limitOption == null
      ? ExamConfig.defaultMaxViolations
      : int.tryParse(limitOption) ??
            _usage('--max-violations harus berupa angka.');

  final String payload;
  final ExamConfig config;
  try {
    payload = ExamConfig.encode(
      name: options['name'] ?? Uri.parse(url).host,
      url: url,
      allowedHosts: options['hosts']?.split(',').map((h) => h.trim()).toList(),
      quitPassword: password,
      maxViolations: maxViolations,
    );
    // Round-trip through the app's parser so a bad config fails here, not in
    // the exam room.
    config = ExamConfig.parse(payload);
    if (!await config.checkQuitPassword(password)) {
      _usage('Verifikasi quit password gagal.');
    }
  } on ExamConfigException catch (e) {
    _usage(e.message);
  }

  stderr.writeln('Ujian    : ${config.name}');
  stderr.writeln('URL      : ${config.url}');
  stderr.writeln('Host     : ${config.allowedHosts.join(', ')}');
  stderr.writeln(
    'Password : ${password.length} karakter, PBKDF2 '
    '${config.quitPassword.iterations} iterasi',
  );
  stderr.writeln(
    'Batas    : ${config.maxViolations == 0 ? 'tanpa batas pelanggaran' : 'ujian dihentikan pada pelanggaran ke-${config.maxViolations}'}',
  );
  stderr.writeln('ConfigKey: ${config.configKey}');
  if (password.length < 12) {
    stderr.writeln(
      'Saran    : password ${QuitPassword.minLength}-11 karakter bisa ditebak '
      'dari QR dengan komputer kuat; pakai 12+ karakter.',
    );
  }
  stderr.writeln();
  stdout.writeln(payload);
}

Never _usage(String error) {
  stderr.writeln(error);
  stderr.writeln(
    'Pemakaian: dart run tool/make_qr.dart --url <https://...> '
    '--password <minimal ${QuitPassword.minLength} karakter> '
    '[--name <nama>] [--hosts <host1,*.host2>] '
    '[--max-violations <0-${ExamConfig.maxMaxViolations}, '
    'default ${ExamConfig.defaultMaxViolations}, 0 = tanpa batas>]',
  );
  exit(64);
}
