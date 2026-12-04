// Generates the QR content for an Aegis exam.
//
//   dart run tool/make_qr.dart --name "UTS Kalkulus" \
//     --url https://lms.example.ac.id/mod/quiz/view.php?id=42 \
//     --hosts lms.example.ac.id,*.gstatic.com --password rahasia
//
// Paste the printed `aegis:...` text into any QR code generator and show the
// resulting QR to students.
import 'dart:io';

import 'package:aegis/models/exam_config.dart';

void main(List<String> args) {
  final options = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--') || i + 1 >= args.length) {
      _usage('Argumen tidak dikenal: $arg');
    }
    options[arg.substring(2)] = args[++i];
  }

  final url = options['url'] ?? _usage('--url wajib diisi.');
  final payload = ExamConfig.encode(
    name: options['name'] ?? Uri.parse(url).host,
    url: url,
    allowedHosts: options['hosts']?.split(',').map((h) => h.trim()).toList(),
    quitPassword: options['password'],
  );

  // Round-trip through the app's parser so a bad config fails here, not in class.
  try {
    final config = ExamConfig.parse(payload);
    stderr.writeln('Ujian   : ${config.name}');
    stderr.writeln('URL     : ${config.url}');
    stderr.writeln('Host    : ${config.allowedHosts.join(', ')}');
    stderr.writeln('Password: ${config.hasQuitPassword ? 'ya' : 'tidak'}');
    stderr.writeln('ConfigKey: ${config.configKey}');
    stderr.writeln();
  } on ExamConfigException catch (e) {
    _usage(e.message);
  }
  stdout.writeln(payload);
}

Never _usage(String error) {
  stderr.writeln(error);
  stderr.writeln(
    'Pemakaian: dart run tool/make_qr.dart --url <https://...> '
    '[--name <nama>] [--hosts <host1,*.host2>] [--password <password>]',
  );
  exit(64);
}
