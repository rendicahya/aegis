import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/exam_config.dart';

class Violation {
  Violation(this.reason, [DateTime? time]) : time = time ?? DateTime.now();

  final String reason;
  final DateTime time;

  Map<String, String> toJson() => {
    'reason': reason,
    'time': time.toIso8601String(),
  };

  static Violation? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final reason = json['reason'];
    final time = DateTime.tryParse(json['time'] as String? ?? '');
    if (reason is! String || time == null) return null;
    return Violation(reason, time);
  }
}

/// An exam that was started and not yet ended with the quit password.
class ExamSession {
  ExamSession(this.config, this.violations);

  final ExamConfig config;
  final List<Violation> violations;
}

/// Persists the running exam so that killing the app does not end it: the
/// next launch goes straight back into the locked exam.
class SessionStore {
  static const _configKey = 'aegis.session.config';
  static const _violationsKey = 'aegis.session.violations';

  final _prefs = SharedPreferencesAsync();

  Future<ExamSession?> load() async {
    final raw = await _prefs.getString(_configKey);
    if (raw == null) return null;
    final ExamConfig config;
    try {
      config = ExamConfig.parse(raw);
    } on ExamConfigException {
      // Stored by an older, incompatible version; nothing to resume.
      await clear();
      return null;
    }
    final violations = <Violation>[];
    final stored = await _prefs.getString(_violationsKey);
    if (stored != null) {
      try {
        final list = jsonDecode(stored);
        if (list is List) {
          violations.addAll(list.map(Violation.fromJson).nonNulls);
        }
      } on FormatException {
        // Corrupt log; keep the session, drop the log.
      }
    }
    return ExamSession(config, violations);
  }

  Future<void> save(ExamConfig config, List<Violation> violations) async {
    await _prefs.setString(_configKey, config.raw);
    await _prefs.setString(
      _violationsKey,
      jsonEncode([for (final v in violations) v.toJson()]),
    );
  }

  Future<void> clear() async {
    await _prefs.remove(_configKey);
    await _prefs.remove(_violationsKey);
  }
}
