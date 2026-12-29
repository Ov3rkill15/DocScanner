import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/recipe_extensions.dart';
import '../../models/scan_page.dart';
import 'editor_controller.dart';

/// A small picture of [page] as it is now, or an icon until there is one.
class PageThumbnail extends StatelessWidget {
  final EditorController controller;
  final ScanPage page;

  const PageThumbnail(this.controller, this.page, {super.key});

  @override
  Widget build(BuildContext context) {
    final rendered = controller.filmstripBytesFor(page);
    if (rendered != null) {
      return Image.memory(rendered, fit: BoxFit.cover, gaplessPlayback: true);
    }
    // An edited page must not show up as the whole photo first.
    final displayFile = File(page.displayPath);
    if ((page.thumbnailPath != null || page.recipe.showsWholePhoto) &&
        displayFile.existsSync()) {
      return Image.file(
        displayFile,
        fit: BoxFit.cover,
        cacheWidth: 140,
        filterQuality: FilterQuality.low,
      );
    }
    final pal = AppPalette.of(context);
    return Container(
      color: pal.tray,
      alignment: Alignment.center,
      child: Icon(LucideIcons.fileText, size: 16, color: pal.mute),
    );
  }
}
