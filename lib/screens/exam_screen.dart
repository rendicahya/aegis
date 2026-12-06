import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../models/exam_config.dart';
import '../services/google_auth.dart';
import '../services/lockdown_service.dart';
import '../services/session_store.dart';
import '../widgets/password_dialog.dart';
import 'home_screen.dart';

/// `unsafe`: a keyboard or accessibility service that isn't allowed is
/// enabled; the phone isn't pinned yet, so the student can turn it off.
/// `stopped`: the violation limit was reached. The exam can't be resumed,
/// only ended with the quit password.
enum _Phase { unsafe, waitingForPin, running, violation, stopped }

class ExamScreen extends StatefulWidget {
  const ExamScreen({super.key, required this.config, this.identity})
    : restoredViolations = const [],
      restored = false;

  /// Re-enters an exam that was still running when the app was killed. A
  /// web exam page is still signed in from before, in the webview.
  ExamScreen.restore({super.key, required ExamSession session})
    : config = session.config,
      identity = null,
      restoredViolations = session.violations,
      restored = true;

  final ExamConfig config;

  /// The student, for an encrypted exam ([ExamConfig.signIn]).
  final StudentIdentity? identity;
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

  /// What a web exam page last reported: wait, intro, running, pending
  /// (answers not yet on the server), sent, or error.
  String _pageState = '';

  /// The exam's title, from the page.
  String? _pageTitle;

  /// Calls for the exam page made before its webview existed.
  final List<String> _pageCalls = [];

  /// What has to be turned off before the exam ([_Phase.unsafe]).
  List<EnvironmentProblem> _problems = const [];

  ExamConfig get _config => widget.config;

  @override
  void initState() {
    super.initState();
    _violations.addAll(widget.restoredViolations);
    if (widget.restored) {
      if (_config.stopsAt(_violations.length)) {
        // Killed after the exam was stopped: it stays stopped. Tell the page
        // again in case the app died before it heard.
        _phase = _Phase.stopped;
        _callPage('aegisStopped', _violations.last.reason);
      } else {
        _pendingViolation = 'Aplikasi ditutup paksa saat ujian berlangsung.';
      }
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
      onEnvironmentChanged: (problems) {
        if (problems.isNotEmpty) {
          _flag('Diaktifkan saat ujian: ${problems.join(', ')}.');
        }
      },
    );
    _lifecycle = AppLifecycleListener(
      onHide: () => _flag('Aplikasi ditinggalkan.'),
      // Back from the settings: check again.
      onResume: () {
        if (_phase == _Phase.unsafe) _prepare();
      },
    );
    if (_phase == _Phase.stopped) {
      // Nothing more to answer; the page only needs to send what it has.
      _startLockdown();
    } else {
      _prepare();
    }
  }

  /// Checks the keyboards and accessibility services before pinning, while
  /// the student can still go to the settings to turn them off.
  Future<void> _prepare() async {
    final problems = await _lockdown.environmentProblems();
    if (!mounted || _phase != _Phase.unsafe && _phase != _Phase.waitingForPin) {
      return;
    }
    setState(() {
      _problems = problems;
      _phase = problems.isEmpty ? _Phase.waitingForPin : _Phase.unsafe;
    });
    if (problems.isEmpty) _startLockdown();
  }

  void _startLockdown() {
    _lockdown.start();
    _pinWatch ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkPin(),
    );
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
    await _prepare();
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
    } else if (_phase == _Phase.running && !locked) {
      _flag('Kunci layar dilepas.');
    }
    // A stopped exam still loads its page, under the overlay, so the page
    // can send answers waiting for a connection and learn the exam was stopped.
    if (!_webStarted &&
        (_phase == _Phase.running || _phase == _Phase.stopped)) {
      _webStarted = true;
      await _createWebView();
    }
  }

  void _flag(String reason) {
    if (_quitting || _phase != _Phase.running) return;
    setState(() {
      _violations.add(Violation(reason));
      _phase = _config.stopsAt(_violations.length)
          ? _Phase.stopped
          : _Phase.violation;
    });
    _store.save(_config, _violations);
    // An encrypted exam records violations with the answers, for the teacher.
    _callPage('aegisViolation', reason);
    if (_phase == _Phase.stopped) _callPage('aegisStopped', reason);
  }

  /// Calls `window.<function>(argument)` on an encrypted exam's page, if the
  /// page defines it; queued until the page has loaded.
  void _callPage(String function, String argument) {
    if (!_config.signIn) return;
    final js = 'window.$function && window.$function(${jsonEncode(argument)});';
    final web = _web;
    if (web == null) {
      _pageCalls.add(js);
    } else {
      web.runJavaScript(js).catchError((_) {});
    }
  }

  /// Hands the exam page who the student is and which phone this is.
  Future<void> _sendIdentity(WebViewController controller) async {
    final identity = widget.identity;
    final bridge = {
      'deviceId': await LockdownService.deviceId(),
      'platform': 'android',
      'app': 'Aegis/1.1',
      'maxViolations': _config.maxViolations,
      'examKey': ?_config.examKey,
      if (identity != null) ...{
        'idToken': identity.idToken,
        'email': identity.email,
        'name': identity.name,
      },
    };
    await controller.runJavaScript(
      'window.__aegis = ${jsonEncode(bridge)};'
      "window.dispatchEvent(new Event('aegis-ready'));",
    );
  }

  void _onPageMessage(JavaScriptMessage message) {
    try {
      final data = jsonDecode(message.message);
      if (data is Map && data['state'] is String) _pageState = data['state'];
    } on FormatException {
      return;
    }
    _web?.getTitle().then((title) {
      if (mounted && title != null && title.isNotEmpty && title != _pageTitle) {
        setState(() => _pageTitle = title);
      }
    });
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
        onPageFinished: (_) async {
          if (!_config.signIn) return;
          try {
            await _sendIdentity(controller);
            final calls = List.of(_pageCalls);
            _pageCalls.clear();
            for (final js in calls) {
              await controller.runJavaScript(js);
            }
          } catch (_) {
            // The page isn't the exam page (or went away); nothing to tell.
          }
        },
      ),
    );
    if (_config.signIn) {
      await controller.addJavaScriptChannel(
        'AegisBridge',
        onMessageReceived: _onPageMessage,
      );
    }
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
    // Leaving also clears the webview's storage, where answers wait for a
    // connection, so warn while an encrypted exam isn't finished and sent.
    final warning = switch (_pageState) {
      'pending' =>
        'Masih ada jawaban yang belum terkirim ke server. Jika keluar sekarang, '
            'jawaban itu hilang. Tunggu sampai HP tersambung internet.',
      'running' =>
        'Ujian belum diselesaikan. Jawaban yang sudah terkirim tetap dinilai, '
            'tetapi mahasiswa tidak bisa melanjutkan di HP ini.',
      _ => null,
    };
    if (warning != null) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Keluar dari ujian?'),
          content: Text(warning),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Batal'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Tetap keluar'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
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
          title: Text(
            _pageTitle ?? _config.name,
            overflow: TextOverflow.ellipsis,
          ),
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
            if (_phase == _Phase.unsafe)
              _UnsafePrompt(
                problems: _problems,
                onOpenSettings: (keyboard) =>
                    _lockdown.openSettings(keyboard: keyboard),
                onRetry: _prepare,
              ),
            if (_phase == _Phase.waitingForPin) _PinPrompt(onRetry: _engage),
            if (_phase == _Phase.violation)
              _ViolationOverlay(
                violation: _violations.last,
                count: _violations.length,
                limit: _config.maxViolations,
                onResume: _resume,
              ),
            if (_phase == _Phase.stopped)
              _ViolationOverlay(
                violation: _violations.last,
                count: _violations.length,
                limit: _config.maxViolations,
                stopped: true,
                onResume: _quit,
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
                'Kunci layar untuk memulai',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const Text(
                'Selama ujian, HP dikunci di Aegis: aplikasi lain, beranda, dan '
                'notifikasi tidak bisa dibuka. Setujui dialog Android yang '
                'muncul (tombolnya bisa bertuliskan "Sematkan", "Pin", atau '
                '"Mulai"). Jika dialog tidak muncul, aktifkan "Sematkan '
                'aplikasi" / "App pinning" di Pengaturan > Keamanan, lalu '
                'coba lagi.',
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

class _UnsafePrompt extends StatelessWidget {
  const _UnsafePrompt({
    required this.problems,
    required this.onOpenSettings,
    required this.onRetry,
  });

  final List<EnvironmentProblem> problems;
  final void Function(bool keyboard) onOpenSettings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final keyboards = problems.where((p) => p.isKeyboard).toList();
    final services = problems.where((p) => !p.isKeyboard).toList();
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.keyboard_alt_outlined,
                size: 64,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 16),
              Text(
                'Matikan dulu sebelum ujian',
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              const Text(
                'Selama ujian hanya keyboard bawaan HP yang boleh aktif, dan '
                'semua layanan aksesibilitas harus dimatikan. Matikan yang '
                'berikut ini:',
                textAlign: TextAlign.center,
              ),
              if (keyboards.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Keyboard', style: theme.textTheme.titleSmall),
                for (final p in keyboards) Text(p.label),
                const SizedBox(height: 4),
                const Text(
                  'Nonaktifkan keyboard ini, lalu pakai keyboard bawaan HP.',
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: () => onOpenSettings(true),
                  child: const Text('Buka pengaturan keyboard'),
                ),
              ],
              if (services.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Aksesibilitas', style: theme.textTheme.titleSmall),
                for (final p in services) Text(p.label),
                TextButton(
                  onPressed: () => onOpenSettings(false),
                  child: const Text('Buka pengaturan aksesibilitas'),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: onRetry,
                child: const Text('Periksa lagi'),
              ),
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
    required this.limit,
    required this.onResume,
    this.stopped = false,
  });

  final Violation violation;
  final int count;

  /// The violation that stops the exam; 0 for none.
  final int limit;

  /// The limit was reached: the button ends the session instead of resuming.
  final bool stopped;

  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final t = violation.time;
    final time =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'
        ':${t.second.toString().padLeft(2, '0')}';
    final color = stopped ? Colors.grey.shade900 : Colors.red.shade800;
    final String advice;
    if (stopped) {
      advice =
          'Batas $limit pelanggaran tercapai. Ujian dihentikan dan tidak bisa '
          'dilanjutkan di HP ini. Panggil dosen/pengawas untuk mengakhiri sesi.';
    } else if (limit > 0) {
      final left = limit - count;
      advice =
          'Panggil dosen/pengawas untuk melanjutkan ujian.\n'
          '${left == 1 ? 'Satu pelanggaran lagi' : '$left pelanggaran lagi'}, '
          'ujian dihentikan.';
    } else {
      advice = 'Panggil dosen/pengawas untuk melanjutkan ujian.';
    }
    return ColoredBox(
      color: color,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                stopped ? Icons.block : Icons.gpp_bad_outlined,
                size: 72,
                color: Colors.white,
              ),
              const SizedBox(height: 16),
              Text(
                stopped ? 'Ujian dihentikan' : 'Pelanggaran terdeteksi',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${violation.reason}\nPukul $time · pelanggaran ke-$count'
                '${limit > 0 ? ' dari $limit' : ''}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
              const SizedBox(height: 8),
              Text(
                advice,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 24),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: color,
                ),
                onPressed: onResume,
                child: Text(stopped ? 'Akhiri sesi' : 'Lanjutkan ujian'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
