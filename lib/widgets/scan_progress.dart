import 'package:flutter/material.dart';

import '../config/app_theme.dart';

/// Runs [work] with a progress layer that shows [label] over the current screen.
Future<T> runWithProgress<T>(
  BuildContext context,
  String label,
  Future<T> Function() work,
) async {
  final entry = OverlayEntry(builder: (_) => _ProgressLayer(label));
  Overlay.of(context, rootOverlay: true).insert(entry);
  try {
    return await work();
  } finally {
    entry.remove();
    entry.dispose();
  }
}

/// Runs [scan] with a progress layer. The scanner covers the layer while it is open, so people see it only in the two gaps that
/// used to look frozen: before the scanner appears and while its pages are being copied.
Future<List<String>> runWithScanProgress(
  BuildContext context,
  Future<List<String>> Function() scan,
) async {
  if (_scanInProgress) return const [];
  _scanInProgress = true;
  try {
    return await runWithProgress(context, 'Menyiapkan pindaian', scan);
  } finally {
    _scanInProgress = false;
  }
}

bool _scanInProgress = false;

class _ProgressLayer extends StatelessWidget {
  final String label;

  const _ProgressLayer(this.label);

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Stack(
      children: [
        const ModalBarrier(dismissible: false, color: Color(0x66000000)),
        Center(
          child: Semantics(
            liveRegion: true,
            child: Material(
              color: pal.elevated,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 18,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: pal.accent,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      label,
                      style: AppTheme.jakarta(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: pal.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
