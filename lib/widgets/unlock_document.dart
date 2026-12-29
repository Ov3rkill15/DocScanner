import 'package:flutter/material.dart';

import '../config/app_theme.dart';
import '../models/scan_document.dart';
import '../services/native_scanner_channel.dart';

/// Asks for a fingerprint or the screen lock when [document] is locked. Returns whether it may be
/// opened, changed or deleted.
Future<bool> unlockDocument(
  BuildContext context,
  NativeScannerChannel channel,
  ScanDocument document,
) => unlockDocuments(context, channel, [document]);

/// Like [unlockDocument] for something done to several [documents]: one fingerprint is enough for
/// all that are locked.
Future<bool> unlockDocuments(
  BuildContext context,
  NativeScannerChannel channel,
  Iterable<ScanDocument> documents,
) => unlockNamed(context, channel, [
  for (final document in documents)
    if (document.isLocked) document.name,
]);

/// Asks for a fingerprint or the screen lock for the [locked] documents, given by name.
Future<bool> unlockNamed(
  BuildContext context,
  NativeScannerChannel channel,
  List<String> locked,
) async {
  if (locked.isEmpty) return true;
  final ok = await channel.authenticateBiometric(
    title: locked.length == 1
        ? 'Buka "${locked.single}"'
        : 'Buka ${locked.length} dokumen terkunci',
    subtitle: 'Gunakan sidik jari atau kunci layar perangkat',
  );
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: AppColors.crimson,
        content: Text(
          'Verifikasi gagal atau dibatalkan',
          style: TextStyle(color: Colors.white),
        ),
      ),
    );
  }
  return ok;
}
