import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter/services.dart';

/// Dart side of the `aegis/lockdown` platform channel (see MainActivity.kt).
/// A keyboard that didn't come with the phone, or an accessibility service:
/// neither may be enabled during an exam.
class EnvironmentProblem {
  const EnvironmentProblem({required this.isKeyboard, required this.label});

  factory EnvironmentProblem._fromMap(Object? map) {
    final m = map is Map ? map : const {};
    return EnvironmentProblem(
      isKeyboard: m['kind'] == 'keyboard',
      label: m['label'] is String ? m['label'] as String : '?',
    );
  }

  final bool isKeyboard;
  final String label;

  @override
  String toString() =>
      '${isKeyboard ? 'keyboard' : 'layanan aksesibilitas'} "$label"';
}

class LockdownService {
  LockdownService({this.onFocusChanged, this.onEnvironmentChanged}) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'focusChanged':
          onFocusChanged?.call(call.arguments as bool);
        case 'environmentChanged':
          onEnvironmentChanged?.call(_problems(call.arguments));
      }
    });
  }

  static const _channel = MethodChannel('aegis/lockdown');

  /// Called with `false` when the exam window loses focus (notification shade,
  /// system dialog, another app on top) and `true` when it regains it.
  final void Function(bool hasFocus)? onFocusChanged;

  /// Called during an exam when the enabled keyboards or accessibility
  /// services change, with what is now enabled that isn't allowed.
  final void Function(List<EnvironmentProblem> problems)? onEnvironmentChanged;

  static List<EnvironmentProblem> _problems(Object? list) => [
    if (list is List) ...list.map(EnvironmentProblem._fromMap),
  ];

  /// Enabled keyboards that didn't come with the phone, and enabled
  /// accessibility services. They could search, translate, or read the exam
  /// off the screen, so they have to be turned off before an exam starts.
  Future<List<EnvironmentProblem>> environmentProblems() async => _problems(
    await _channel.invokeMethod<List<Object?>>('environmentProblems'),
  );

  /// Opens the keyboard settings, or the accessibility settings.
  Future<void> openSettings({required bool keyboard}) =>
      _channel.invokeMethod<void>(
        'openSettings',
        keyboard ? 'keyboard' : 'accessibility',
      );

  /// Lockdown is implemented on Android only for now. iOS needs Assessment
  /// Mode (AEAssessmentSession) and a Mac to build; see README.
  static bool get isSupported => Platform.isAndroid;

  Future<void> start() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await Clipboard.setData(const ClipboardData(text: ''));
    await _channel.invokeMethod<void>('startLockdown');
  }

  Future<void> stop() async {
    await _channel.invokeMethod<void>('stopLockdown');
    await Clipboard.setData(const ClipboardData(text: ''));
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  Future<bool> isLocked() async =>
      await _channel.invokeMethod<bool>('isLocked') ?? false;

  /// An ID for this phone that stays the same for Aegis (also after
  /// reinstalling), so an exam can be taken by one student per phone. Only a
  /// hash of Android's ID leaves the phone.
  static Future<String> deviceId() async {
    final id = await _channel.invokeMethod<String>('deviceId') ?? '';
    return sha256
        .convert(utf8.encode('aegis-device:$id'))
        .toString()
        .substring(0, 32);
  }

  void dispose() => _channel.setMethodCallHandler(null);
}
