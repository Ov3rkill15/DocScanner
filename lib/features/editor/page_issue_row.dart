import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../camera/captured_page.dart';

/// Says why this page was marked while scanning, and what can be done about it.
class PageIssueRow extends StatelessWidget {
  final String issue;
  final VoidCallback onCrop;
  final VoidCallback onAccept;

  const PageIssueRow(
    this.issue, {
    super.key,
    required this.onCrop,
    required this.onAccept,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final isOutline = issue == PageIssue.outline.label;
    final buttonStyle = TextButton.styleFrom(
      backgroundColor: pal.track,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      minimumSize: const Size(0, 36),
      shape: const StadiumBorder(),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              isOutline
                  ? 'Tepi belum pasti'
                  : issue == PageIssue.blurry.label
                  ? 'Foto ini buram'
                  : 'Mirip halaman lain',
              style: AppTheme.jakarta(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: pal.amberLabel,
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                if (isOutline)
                  TextButton(
                    style: buttonStyle,
                    onPressed: onCrop,
                    child: const Text('Atur tepi'),
                  ),
                TextButton(
                  style: buttonStyle,
                  onPressed: onAccept,
                  child: const Text('Sudah benar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
