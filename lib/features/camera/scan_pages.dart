import 'package:flutter/material.dart';

import '../../services/native_scanner_channel.dart';
import '../../services/settings_service.dart';
import '../../widgets/scan_progress.dart';
import 'camera_screen.dart';
import 'review_screen.dart';

/// Scans pages with the in-app camera when it is turned on, otherwise with Google's scanner.
///
/// Returns an empty list when the user cancels. If the in-app camera cannot run on this phone,
/// Google's scanner opens instead, so scanning always works.
///
/// [review] shows all pages afterwards so their outlines can be corrected. Turn it off where the
/// next screen already offers that.
Future<List<String>> scanPages(
  BuildContext context,
  NativeScannerChannel channel, {
  bool review = true,
}) async {
  if (SettingsService.notifier.value.useInAppCamera) {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final result = await navigator.push<CameraResult>(
      MaterialPageRoute(builder: (_) => CameraScreen(channel: channel)),
    );
    switch (result) {
      case null:
        return const [];
      case CameraPages(:final pages):
        if (review) {
          final go = await navigator.push<bool>(
            MaterialPageRoute(builder: (_) => ReviewScreen(pages: pages)),
          );
          if (go != true) return const [];
        }
        return [for (final page in pages) page.path];
      case CameraUnavailable(:final reason):
        messenger.showSnackBar(
          SnackBar(content: Text('$reason. Memakai pemindai Google.')),
        );
    }
    if (!context.mounted) return const [];
  }
  return runWithScanProgress(context, channel.scanDocument);
}
