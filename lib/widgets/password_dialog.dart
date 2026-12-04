import 'dart:async';

import 'package:flutter/material.dart';

/// Slows down guessing: after [freeAttempts] wrong passwords, each further
/// mistake locks input for twice as long as the previous one (30 s, 60 s, ...).
/// Shared by every password prompt for the lifetime of the app.
class _AttemptLimiter {
  static const freeAttempts = 3;
  static const baseLockout = Duration(seconds: 30);

  int failures = 0;
  DateTime? lockedUntil;

  Duration get remaining {
    final until = lockedUntil;
    if (until == null) return Duration.zero;
    final left = until.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  void fail() {
    failures++;
    if (failures >= freeAttempts) {
      lockedUntil = DateTime.now().add(
        baseLockout * (1 << (failures - freeAttempts).clamp(0, 6)),
      );
    }
  }

  void succeed() {
    failures = 0;
    lockedUntil = null;
  }
}

final _limiter = _AttemptLimiter();

/// Asks for the proctor password. Returns true once [check] accepts it,
/// false/null if cancelled.
Future<bool?> showPasswordDialog(
  BuildContext context, {
  required String title,
  required String message,
  required Future<bool> Function(String password) check,
  String confirmLabel = 'OK',
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PasswordDialog(
      title: title,
      message: message,
      check: check,
      confirmLabel: confirmLabel,
    ),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({
    required this.title,
    required this.message,
    required this.check,
    required this.confirmLabel,
  });

  final String title;
  final String message;
  final Future<bool> Function(String password) check;
  final String confirmLabel;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _field = TextEditingController();
  String? _error;
  bool _checking = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _startCountdown() {
    _tick?.cancel();
    if (_limiter.remaining == Duration.zero) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_limiter.remaining == Duration.zero) timer.cancel();
      if (mounted) setState(() {});
    });
  }

  Future<void> _submit() async {
    if (_checking || _limiter.remaining > Duration.zero) return;
    final password = _field.text;
    if (password.isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    final ok = await widget.check(password);
    if (!mounted) return;
    if (ok) {
      _limiter.succeed();
      Navigator.of(context).pop(true);
      return;
    }
    _limiter.fail();
    _field.clear();
    setState(() {
      _checking = false;
      _error = 'Password salah.';
    });
    _startCountdown();
  }

  @override
  Widget build(BuildContext context) {
    final wait = _limiter.remaining;
    final locked = wait > Duration.zero;
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message),
          const SizedBox(height: 16),
          TextField(
            controller: _field,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            enabled: !_checking && !locked,
            decoration: InputDecoration(
              labelText: 'Quit password dari dosen',
              errorText: locked
                  ? 'Terlalu banyak percobaan. Coba lagi dalam '
                        '${wait.inSeconds + 1} detik.'
                  : _error,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _checking ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _checking || locked ? null : _submit,
          child: _checking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
