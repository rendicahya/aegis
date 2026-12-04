import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter/services.dart';

/// Dart side of the `aegis/lockdown` platform channel (see MainActivity.kt).
class LockdownService {
  LockdownService({this.onFocusChanged}) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'focusChanged') {
        onFocusChanged?.call(call.arguments as bool);
      }
    });
  }

  static const _channel = MethodChannel('aegis/lockdown');

  /// Called with `false` when the exam window loses focus (notification shade,
  /// system dialog, another app on top) and `true` when it regains it.
  final void Function(bool hasFocus)? onFocusChanged;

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
