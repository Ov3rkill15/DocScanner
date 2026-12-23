import 'package:flutter/material.dart';

import '../../services/native_scanner_channel.dart';
import '../../services/settings_service.dart';
import '../../widgets/scan_progress.dart';
import 'camera_screen.dart';

/// Scans pages with the in-app camera when it is turned on, otherwise with Google's scanner.
///
/// Returns an empty list when the user cancels. If the in-app camera cannot run on this phone,
/// Google's scanner opens instead, so scanning always works.
Future<List<String>> scanPages(
  BuildContext context,
  NativeScannerChannel channel,
) async {
  if (SettingsService.notifier.value.useInAppCamera) {
    final messenger = ScaffoldMessenger.of(context);
    final result = await Navigator.of(context).push<CameraResult>(
      MaterialPageRoute(builder: (_) => CameraScreen(channel: channel)),
    );
    switch (result) {
      case null:
        return const [];
      case CameraPages(:final paths):
        return paths;
      case CameraUnavailable(:final reason):
        messenger.showSnackBar(
          SnackBar(content: Text('$reason. Memakai pemindai Google.')),
        );
    }
    if (!context.mounted) return const [];
  }
  return runWithScanProgress(context, channel.scanDocument);
}
