import 'package:flutter/foundation.dart';

import '../../services/scan_session.dart';

/// Why the user should look at a page again.
enum PageIssue {
  blurry('Buram'),
  repeated('Mirip'),
  outline('Cek tepi');

  final String label;

  const PageIssue(this.label);

  static PageIssue? named(String? label) =>
      values.where((issue) => issue.label == label).firstOrNull;
}

@immutable
class CapturedPage {
  final String path;
  final Uint8List? thumbnail;
  final PageIssue? issue;

  const CapturedPage(this.path, this.thumbnail, {this.issue});

  /// A page that was scanned before, with what is still known about it.
  CapturedPage.known(this.path)
      : thumbnail = null,
        issue = PageIssue.named(ScanSession.issueOf(path));

  /// The same page after the user set its outline. A blurred photo stays blurred.
  CapturedPage withOutlineChecked() => CapturedPage(
        path,
        thumbnail,
        issue: issue == PageIssue.outline ? null : issue,
      );

  CapturedPage withThumbnail(Uint8List thumbnail) =>
      CapturedPage(path, thumbnail, issue: issue);
}
