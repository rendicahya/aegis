import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../models/exam_config.dart';
import '../services/google_auth.dart';
import 'exam_screen.dart';

/// Before an encrypted exam: the student signs in with their Google account, then
/// the exam opens locked.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.config});

  final ExamConfig config;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final identity = await GoogleAuth.signIn();
      if (!mounted) return;
      // Whole addresses in the list are the teacher's; students are told
      // the domains.
      final domains = widget.config.emailDomains.where((d) => !d.contains('@'));
      if (!widget.config.allowsEmail(identity.email)) {
        setState(() {
          _busy = false;
          _error =
              '${identity.email} tidak bisa dipakai untuk ujian ini. Masuk '
              'dengan akun ${domains.map((d) => '@$d').join(' atau ')}.';
        });
        return;
      }
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ExamScreen(config: widget.config, identity: identity),
        ),
      );
    } on GoogleSignInException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.code == GoogleSignInExceptionCode.canceled
            ? null
            : 'Gagal masuk dengan Google. Periksa koneksi lalu coba lagi.'
                  '${e.description == null ? '' : '\n(${e.description})'}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Gagal masuk dengan Google: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Masuk untuk ujian')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.account_circle_outlined,
                    size: 80,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Masuk dengan akun Google kampus Anda',
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Jawaban dan nilai Anda tercatat atas nama akun ini. '
                    'HP ini hanya bisa dipakai oleh satu mahasiswa untuk ujian '
                    'ini, jadi pastikan Anda memilih akun sendiri.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _signIn,
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.login),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('Masuk dengan Google'),
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
