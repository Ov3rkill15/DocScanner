import 'package:flutter/foundation.dart';

/// Why the user should look at a page again.
enum PageIssue {
  blurry('Buram'),
  repeated('Mirip'),
  outline('Cek tepi');

  final String label;

  const PageIssue(this.label);
}

@immutable
class CapturedPage {
  final String path;
  final Uint8List? thumbnail;
  final PageIssue? issue;

  const CapturedPage(this.path, this.thumbnail, {this.issue});

  /// The same page after the user set its outline. A blurred photo stays blurred.
  CapturedPage withOutlineChecked() => CapturedPage(
        path,
        thumbnail,
        issue: issue == PageIssue.outline ? null : issue,
      );

  CapturedPage withThumbnail(Uint8List thumbnail) =>
      CapturedPage(path, thumbnail, issue: issue);
}
