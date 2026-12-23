import 'package:flutter/material.dart';

import '../../services/native_scanner_channel.dart';
import '../../services/scan_session.dart';
import '../../services/settings_service.dart';
import '../../widgets/scan_progress.dart';
import 'camera_screen.dart';
import 'captured_page.dart';
import 'review_screen.dart';

/// Scans pages with the in-app camera when it is turned on, otherwise with Google's scanner.
///
/// Returns an empty list when the user cancels. If the in-app camera cannot run on this phone,
/// Google's scanner opens instead, so scanning always works.
///
/// With [pageLimit] at most that many pages are returned, and the in-app camera closes by itself
/// once it has them.
///
/// The caller must pass the paths to [ScanSession.release] when it is done with them.
Future<List<String>> scanPages(
  BuildContext context,
  NativeScannerChannel channel, {
  int? pageLimit,
}) async {
  if (SettingsService.notifier.value.useInAppCamera) {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final result = await navigator.push<CameraResult>(
      MaterialPageRoute(
        builder: (_) => CameraScreen(channel: channel, pageLimit: pageLimit),
      ),
    );
    switch (result) {
      case null:
        return const [];
      case CameraPages(:final pages):
        // The camera may have caught one more before it closed.
        final wanted = pages.take(pageLimit ?? pages.length).toList();
        ScanSession.release([
          for (final page in pages.skip(wanted.length)) page.path,
        ]);
        final kept = await navigator.push<List<CapturedPage>>(
          MaterialPageRoute(
            builder: (_) => ReviewScreen(
              pages: wanted,
              channel: channel,
              pageLimit: pageLimit,
            ),
          ),
        );
        return [for (final page in kept ?? const <CapturedPage>[]) page.path];
      case CameraUnavailable(:final reason):
        messenger.showSnackBar(
          SnackBar(content: Text('$reason. Memakai pemindai Google.')),
        );
    }
    if (!context.mounted) return const [];
  }
  final paths = await runWithScanProgress(context, channel.scanDocument);
  return paths.take(pageLimit ?? paths.length).toList();
}

/// Offers pages that an earlier run of the app left unsaved. Returns the pages to continue with.
Future<List<String>> resumeUnsavedScan(
  BuildContext context,
  NativeScannerChannel channel,
) async {
  final paths = await ScanSession.unsaved();
  if (paths.isEmpty || !context.mounted) return const [];
  final resume = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Lanjutkan scan terakhir?'),
      content: Text('${paths.length} halaman belum sempat disimpan.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('Buang'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Lanjutkan'),
        ),
      ],
    ),
  );
  if (resume == false) await ScanSession.release(paths);
  // Closing the question without an answer keeps the pages for next time.
  if (resume != true || !context.mounted) return const [];
  final kept = await Navigator.of(context).push<List<CapturedPage>>(
    MaterialPageRoute(
      builder: (_) => ReviewScreen(
        pages: [for (final path in paths) CapturedPage(path, null)],
        channel: channel,
      ),
    ),
  );
  return [for (final page in kept ?? const <CapturedPage>[]) page.path];
}
