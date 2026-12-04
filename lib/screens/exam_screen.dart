import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../models/exam_config.dart';
import '../services/lockdown_service.dart';
import '../services/session_store.dart';
import '../widgets/password_dialog.dart';
import 'home_screen.dart';

enum _Phase { waitingForPin, running, violation }

class ExamScreen extends StatefulWidget {
  const ExamScreen({super.key, required this.config})
    : restoredViolations = const [],
      restored = false;

  /// Re-enters an exam that was still running when the app was killed.
  ExamScreen.restore({super.key, required ExamSession session})
    : config = session.config,
      restoredViolations = session.violations,
      restored = true;

  final ExamConfig config;
  final List<Violation> restoredViolations;
  final bool restored;

  @override
  State<ExamScreen> createState() => _ExamScreenState();
}

class _ExamScreenState extends State<ExamScreen> {
  late final LockdownService _lockdown;
  late final AppLifecycleListener _lifecycle;
  Timer? _pinWatch;
  WebViewController? _web;

  _Phase _phase = _Phase.waitingForPin;
  final List<Violation> _violations = [];
  int _progress = 0;
  bool _quitting = false;
  bool _webStarted = false;
  final _store = SessionStore();

  /// Raised as soon as the restored exam is locked again.
  String? _pendingViolation;

  ExamConfig get _config => widget.config;

  @override
  void initState() {
    super.initState();
    _violations.addAll(widget.restoredViolations);
    if (widget.restored) {
      _pendingViolation = 'Aplikasi ditutup paksa saat ujian berlangsung.';
    }
    // Until the quit password is entered, relaunching the app resumes this exam.
    _store.save(_config, _violations);
    _lockdown = LockdownService(
      onFocusChanged: (hasFocus) {
        if (!hasFocus) {
          _flag(
            'Jendela ujian kehilangan fokus (panel notifikasi/aplikasi lain).',
          );
        }
      },
    );
    _lifecycle = AppLifecycleListener(
      onHide: () => _flag('Aplikasi ditinggalkan.'),
    );
    // _phase already starts as waitingForPin; setState is not allowed here.
    _lockdown.start();
    _pinWatch = Timer.periodic(const Duration(seconds: 1), (_) => _checkPin());
  }

  @override
  void dispose() {
    _pinWatch?.cancel();
    _lifecycle.dispose();
    _lockdown.dispose();
    super.dispose();
  }

  Future<void> _engage() async {
    setState(() => _phase = _Phase.waitingForPin);
    await _lockdown.start();
  }

  Future<void> _checkPin() async {
    if (_quitting) return;
    final locked = await _lockdown.isLocked();
    if (!mounted) return;
    if (_phase == _Phase.waitingForPin && locked) {
      setState(() => _phase = _Phase.running);
      final pending = _pendingViolation;
      if (pending != null) {
        _pendingViolation = null;
        _flag(pending);
      }
      if (!_webStarted) {
        _webStarted = true;
        await _createWebView();
      }
    } else if (_phase == _Phase.running && !locked) {
      _flag('Sematan layar dilepas.');
    }
  }

  void _flag(String reason) {
    if (_quitting || _phase != _Phase.running) return;
    setState(() {
      _violations.add(Violation(reason));
      _phase = _Phase.violation;
    });
    _store.save(_config, _violations);
  }

  Future<void> _createWebView() async {
    // Start from a clean session so a previous student's login cannot leak in.
    // A restored exam keeps its cookies so the student stays logged in.
    if (!widget.restored) await WebViewCookieManager().clearCookies();

    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    final baseAgent = await controller.getUserAgent() ?? '';
    await controller.setUserAgent(
      '$baseAgent Aegis/1.0 AegisConfigKey/${_config.configKey}',
    );
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          final uri = Uri.tryParse(request.url);
          if (uri != null && _config.allows(uri)) {
            return NavigationDecision.navigate;
          }
          if (request.isMainFrame && mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text('Akses diblokir: ${uri?.host ?? request.url}'),
                ),
              );
          }
          return NavigationDecision.prevent;
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      ),
    );
    await controller.loadRequest(_config.url);
    if (mounted) setState(() => _web = controller);
  }

  Future<void> _resume() async {
    final ok = await showPasswordDialog(
      context,
      title: 'Lanjutkan ujian',
      message:
          'Dosen/pengawas harus memasukkan quit password untuk melanjutkan.',
      check: _config.checkQuitPassword,
      confirmLabel: 'Lanjutkan',
    );
    if (ok != true || !mounted) return;
    if (await _lockdown.isLocked()) {
      setState(() => _phase = _Phase.running);
    } else {
      await _engage();
    }
  }

  Future<void> _quit() async {
    final ok = await showPasswordDialog(
      context,
      title: 'Akhiri ujian',
      message:
          'Pastikan jawaban sudah dikirim. Sesi hanya bisa diakhiri dengan '
          'quit password dari dosen.',
      check: _config.checkQuitPassword,
      confirmLabel: 'Akhiri',
    );
    if (ok != true || !mounted) return;

    _quitting = true;
    _pinWatch?.cancel();
    final web = _web;
    if (web != null) {
      await web.clearCache();
      await web.clearLocalStorage();
    }
    await WebViewCookieManager().clearCookies();
    await _store.clear();
    await _lockdown.stop();
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
        (_) => false,
      );
    }
  }

  Future<void> _onBack() async {
    final web = _web;
    if (_phase == _Phase.running && web != null && await web.canGoBack()) {
      await web.goBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(_config.name, overflow: TextOverflow.ellipsis),
          actions: [
            if (_violations.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Chip(
                  avatar: const Icon(Icons.warning_amber, size: 18),
                  label: Text('${_violations.length}'),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            IconButton(
              tooltip: 'Muat ulang',
              onPressed: _phase == _Phase.running ? () => _web?.reload() : null,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'Akhiri ujian',
              onPressed: _quit,
              icon: const Icon(Icons.logout),
            ),
          ],
          bottom: _phase == _Phase.running && _progress < 100
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(3),
                  child: LinearProgressIndicator(
                    value: _progress / 100,
                    minHeight: 3,
                  ),
                )
              : null,
        ),
        body: Stack(
          children: [
            // The webview stays mounted under the overlays so exam progress
            // survives a violation.
            if (_web != null) WebViewWidget(controller: _web!),
            if (_phase == _Phase.waitingForPin) _PinPrompt(onRetry: _engage),
            if (_phase == _Phase.violation)
              _ViolationOverlay(
                violation: _violations.last,
                count: _violations.length,

                onResume: _resume,
              ),
          ],
        ),
      ),
    );
  }
}

class _PinPrompt extends StatelessWidget {
  const _PinPrompt({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.push_pin_outlined,
                size: 64,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                'Sematkan layar untuk memulai',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const Text(
                'Pilih "Sematkan" / "Pin" pada dialog yang muncul. Jika dialog tidak '
                'muncul, aktifkan "Sematkan aplikasi" (App pinning) di Pengaturan > '
                'Keamanan, lalu coba lagi.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              FilledButton(onPressed: onRetry, child: const Text('Coba lagi')),
            ],
          ),
        ),
      ),
    );
  }
}

class _ViolationOverlay extends StatelessWidget {
  const _ViolationOverlay({
    required this.violation,
    required this.count,

    required this.onResume,
  });

  final Violation violation;
  final int count;

  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final t = violation.time;
    final time =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'
        ':${t.second.toString().padLeft(2, '0')}';
    return ColoredBox(
      color: Colors.red.shade800,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.gpp_bad_outlined, size: 72, color: Colors.white),
              const SizedBox(height: 16),
              const Text(
                'Pelanggaran terdeteksi',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${violation.reason}\nPukul $time · pelanggaran ke-$count',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
              const SizedBox(height: 8),
              const Text(
                'Panggil dosen/pengawas untuk melanjutkan ujian.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 24),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.red.shade800,
                ),
                onPressed: onResume,
                child: const Text('Lanjutkan ujian'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
