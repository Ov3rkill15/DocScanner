import 'package:flutter/material.dart';

/// Callback shared by [ImageGalleryScreen] and [PdfGalleryScreen] to bubble
/// their multi-select state + actions up to Home's app bar. [onCombinePdf]
/// is only meaningful for the image gallery (combine selected photos into
/// one PDF) — the PDF gallery simply never passes it.
typedef GallerySelectionChanged =
    void Function(
      bool isSelectMode,
      int count,
      VoidCallback onSelectAll,
      VoidCallback onDelete,
      VoidCallback onShare,
      VoidCallback onCancel, [
      VoidCallback? onCombinePdf,
    ]);
