import 'package:flutter/material.dart';

import '../config/app_theme.dart';
import '../models/scan_document.dart';
import '../services/native_scanner_channel.dart';

/// Asks for a fingerprint or the screen lock when [document] is locked. Returns whether it may be
/// opened.
Future<bool> unlockDocument(
  BuildContext context,
  NativeScannerChannel channel,
  ScanDocument document,
) async {
  if (!document.isLocked) return true;
  final ok = await channel.authenticateBiometric(
    title: 'Buka "${document.name}"',
    subtitle: 'Gunakan sidik jari atau kunci layar perangkat',
  );
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: AppColors.crimson,
        content: Text(
          'Verifikasi biometrik gagal atau dibatalkan',
          style: TextStyle(color: Colors.white),
        ),
      ),
    );
  }
  return ok;
}
