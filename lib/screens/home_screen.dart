import 'package:flutter/material.dart';

import '../services/lockdown_service.dart';
import 'scan_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final supported = LockdownService.isSupported;

    return Scaffold(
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
                    Icons.shield_outlined,
                    size: 96,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text('Aegis', style: theme.textTheme.displaySmall),
                  const SizedBox(height: 8),
                  Text(
                    'Browser Khusus Ujian',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 40),
                  if (supported) ...[
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ScanScreen(),
                          ),
                        ),
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('Pindai QR Ujian'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Selama ujian, HP terkunci di Aegis sehingga tidak bisa '
                      'membuka aplikasi lain, tangkapan layar diblokir, dan '
                      'setiap upaya keluar dicatat.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ] else
                    Text(
                      'Mode ujian terkunci belum tersedia di perangkat ini.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
