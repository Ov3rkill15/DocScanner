import 'package:flutter/material.dart';

import '../../models/doc_group.dart';
import '../../services/file_service.dart';
import '../../services/native_scanner_channel.dart';
import '../../services/scan_session.dart';
import '../../services/settings_service.dart';
import '../../widgets/scan_progress.dart';
import '../groups/people_scan.dart';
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
        return _pathsOf(kept);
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

/// Scans one person after another into the group of [people], and returns once all are saved.
///
/// Google's scanner closes after every scan, so with it this is one person at a time.
Future<void> scanPeople(
  BuildContext context,
  NativeScannerChannel channel,
  PeopleScan people,
) async {
  if (SettingsService.notifier.value.useInAppCamera) {
    final messenger = ScaffoldMessenger.of(context);
    final result = await Navigator.of(context).push<CameraResult>(
      MaterialPageRoute(
        builder: (_) => CameraScreen(channel: channel, people: people),
      ),
    );
    if (result is! CameraUnavailable) return;
    messenger.showSnackBar(
      SnackBar(content: Text('${result.reason}. Memakai pemindai Google.')),
    );
    if (!context.mounted) return;
  }
  final paths = await runWithScanProgress(context, channel.scanDocument);
  if (paths.isEmpty) return;
  people.finishCurrent(
    Future.value([for (final path in paths) CapturedPage(path, null)]),
  );
  await people.done;
}

/// Offers pages that an earlier run of the app left unsaved. Returns the pages to continue with.
///
/// Pages scanned for people in a group are saved there right away, without going through them.
///
/// With [recovered] it offers only those pages, for when a scan may be in progress.
Future<List<String>> resumeUnsavedScan(
  BuildContext context,
  NativeScannerChannel channel,
  FileService files, {
  List<String>? recovered,
}) async {
  final paths = recovered == null
      ? await ScanSession.unsaved()
      : await ScanSession.addRecovered(recovered);
  if (paths.isEmpty) return const [];
  final groups = GroupTree(await files.loadGroups(), const []);
  final owned = <ScanOwner, List<String>>{};
  final loose = <String>[];
  for (final path in paths) {
    final owner = ScanSession.ownerOf(path);
    if (owner != null && groups[owner.groupId] != null) {
      (owned[owner] ??= []).add(path);
    } else {
      loose.add(path);
    }
  }
  if (!context.mounted) return const [];
  final names = [for (final owner in owned.keys) owner.name].join(', ');
  final resume = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Lanjutkan scan terakhir?'),
      content: Text(
        '${paths.length} halaman belum sempat disimpan.'
        '${names.isEmpty ? '' : '\n\nMilik $names.'}',
      ),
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
  if (resume != true) return const [];
  for (final MapEntry(key: owner, value: theirs) in owned.entries) {
    try {
      await savePerson(files, owner, [
        for (final path in theirs) CapturedPage.known(path),
      ]);
    } catch (e) {
      // The photos stay, so they are offered again next time.
      debugPrint('resumeUnsavedScan: $e');
    }
  }
  if (loose.isEmpty || !context.mounted) return const [];
  final kept = await Navigator.of(context).push<List<CapturedPage>>(
    MaterialPageRoute(
      builder: (_) => ReviewScreen(
        pages: [for (final path in loose) CapturedPage.known(path)],
        channel: channel,
      ),
    ),
  );
  return _pathsOf(kept);
}

/// Only paths go on to the editor, so what is still wrong with a page is kept next to its photo.
List<String> _pathsOf(List<CapturedPage>? pages) {
  for (final page in pages ?? const <CapturedPage>[]) {
    ScanSession.setIssue(page.path, page.issue?.label);
  }
  return [for (final page in pages ?? const <CapturedPage>[]) page.path];
}
