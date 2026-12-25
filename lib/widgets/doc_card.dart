import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../config/app_theme.dart';
import '../models/scan_document.dart';

/// Document Library Card supporting both GridCard (`isGridView: true`) and ListRow (`isGridView: false`).
/// Wrapped in RepaintBoundary with zero disk syscalls during layout/paint for locked 120Hz scrolling,
/// plus drop-target highlight ring for Drag-and-Drop page grouping on HomeScreen.
class DocCard extends StatelessWidget {
  final ScanDocument document;
  final bool isGridView;
  final bool isSelectMode;
  final bool isSelected;
  final bool isDropTargetHighlighted;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onMoreTap;

  const DocCard({
    super.key,
    required this.document,
    this.isGridView = true,
    this.isSelectMode = false,
    this.isSelected = false,
    this.isDropTargetHighlighted = false,
    required this.onTap,
    this.onLongPress,
    required this.onMoreTap,
  });

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0.1 MB';
    if (bytes < 1024 * 1024) {
      final kb = (bytes / 1024).clamp(1, 999).round();
      return '$kb KB';
    }
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  static String formatShortDate(DateTime dt) {
    final now = DateTime.now();
    final isToday =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    if (isToday) {
      return 'Hari ini, ${DateFormat('HH:mm').format(dt)}';
    }
    return DateFormat('dd MMM yyyy').format(dt);
  }

  Size _previewSheetSize({required bool compact}) {
    final scale = compact ? 0.44 : 1.0;
    final isSheet = document.hasTag(DocumentCategories.idCardSheetTag);
    if (document.category == DocumentCategories.idCard && !isSheet) {
      return Size(116 * scale, 74 * scale);
    }
    if (document.category == DocumentCategories.receipt) {
      return Size(70 * scale, 136 * scale);
    }
    return Size(96 * scale, 136 * scale);
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return RepaintBoundary(
      child: isGridView ? _buildGridCard(pal) : _buildListRow(pal),
    );
  }

  Widget _buildGridCard(AppPalette pal) {
    final Color borderColor = isDropTargetHighlighted
        ? pal.sage
        : (isSelected ? pal.accent : pal.border);
    final double borderWidth =
        (isDropTargetHighlighted || isSelected) ? 2.2 : 1.0;

    final bytes = document.computeApproxBytes();
    final notes = document.issueNotes;
    final metaText = notes.isNotEmpty
        ? notes.join(', ')
        : '${formatShortDate(document.updatedAt)} · ${formatBytes(bytes)}';

    return Material(
      color: isDropTargetHighlighted
          ? pal.sage.withValues(alpha: 0.10)
          : pal.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: borderColor,
              width: borderWidth,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: pal.tray,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Stack(
                    children: [
                      Center(
                        child: _buildStackedPaperPreview(
                          compact: false,
                          pal: pal,
                        ),
                      ),
                      Positioned(
                        top: 8,
                        left: 8,
                        child: _buildCornerBadge(pal),
                      ),
                      if (isSelectMode)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: _buildSelectCheck(pal),
                        ),
                      if (isDropTargetHighlighted)
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: pal.sage,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  LucideIcons.folderInput,
                                  size: 12,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    'Gabung ke sini',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.jakarta(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 2),
                      child: Text(
                        document.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.jakarta(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: pal.ink,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 48,
                    height: 36,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: 'Opsi dokumen',
                      onPressed: onMoreTap,
                      icon: Icon(
                        LucideIcons.ellipsis,
                        size: 18,
                        color: pal.body,
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  metaText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.jakarta(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: notes.isEmpty ? pal.body : pal.amberLabel,
                    tabular: true,
                  ),
                ),
              ),
              if (_displayTags.isNotEmpty) ...[
                const SizedBox(height: 6),
                _buildTagChipsRow(pal),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildListRow(AppPalette pal) {
    final Color borderColor = isDropTargetHighlighted
        ? pal.sage
        : (isSelected ? pal.accent : pal.border);
    final double borderWidth =
        (isDropTargetHighlighted || isSelected) ? 2.2 : 1.0;

    final bytes = document.computeApproxBytes();
    final notes = document.issueNotes;
    final metaText = [
      '${document.pageCount} hal',
      if (notes.isEmpty) ...[
        formatShortDate(document.updatedAt),
        formatBytes(bytes),
      ] else
        ...notes,
    ].join(' · ');

    return Material(
      color: isDropTargetHighlighted
          ? pal.sage.withValues(alpha: 0.10)
          : pal.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: borderColor,
              width: borderWidth,
            ),
          ),
          child: Row(
            children: [
              if (isSelectMode) ...[
                _buildSelectCheck(pal),
                const SizedBox(width: 10),
              ],
              Container(
                width: 66,
                height: 76,
                decoration: BoxDecoration(
                  color: pal.tray,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Stack(
                  children: [
                    Center(
                      child: _buildStackedPaperPreview(
                        compact: true,
                        pal: pal,
                      ),
                    ),
                    if (document.hasSignature || document.hasOcr)
                      Positioned(
                        left: 4,
                        top: 4,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: pal.sage,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            document.hasSignature
                                ? LucideIcons.penTool
                                : LucideIcons.scanText,
                            size: 10,
                            color: Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.jakarta(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: pal.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isDropTargetHighlighted
                          ? 'Lepas di sini untuk menambahkan halaman'
                          : metaText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.jakarta(
                        fontSize: 12,
                        fontWeight: isDropTargetHighlighted
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: isDropTargetHighlighted
                            ? pal.sageSoftText
                            : notes.isEmpty
                                ? pal.body
                                : pal.amberLabel,
                        tabular: true,
                      ),
                    ),
                    if (_displayTags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _buildTagChipsRow(pal),
                    ],
                  ],
                ),
              ),
              SizedBox(
                width: 48,
                height: 48,
                child: IconButton(
                  tooltip: 'Opsi dokumen',
                  onPressed: onMoreTap,
                  icon: Icon(
                    LucideIcons.ellipsis,
                    size: 19,
                    color: pal.body,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<String> get _displayTags {
    if (document.tags.isNotEmpty) {
      return document.tags;
    }
    if (document.category != DocumentCategories.document &&
        document.category != DocumentCategories.all) {
      return [document.category];
    }
    return const [];
  }

  Widget _buildTagChipsRow(AppPalette pal) {
    final all = _displayTags;
    final visible = all.take(2).toList(growable: false);
    final extra = all.length - visible.length;

    return Row(
      children: [
        for (int i = 0; i < visible.length; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Flexible(child: _buildSmartTagPill(visible[i], pal)),
        ],
        if (extra > 0) ...[
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: pal.tray,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '+$extra',
              style: AppTheme.jakarta(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: pal.body,
                tabular: true,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStackedPaperPreview({
    required bool compact,
    required AppPalette pal,
  }) {
    final sheetSize = _previewSheetSize(compact: compact);
    final extraLayers = (document.pageCount - 1).clamp(0, 2);
    final step = compact ? 2.5 : 4.0;
    final thumbPath = document.displayThumbnail;

    return SizedBox(
      width: sheetSize.width + extraLayers * step * 2,
      height: sheetSize.height + extraLayers * step * 2,
      child: Stack(
        alignment: Alignment.center,
        children: [
          for (int i = 0; i < extraLayers; i++)
            Transform.translate(
              offset: Offset(
                step * (extraLayers - i),
                -step * (extraLayers - i),
              ),
              child: Opacity(
                opacity: (1.0 - 0.12 * (extraLayers - i)).clamp(0.5, 1.0),
                child: Container(
                  width: sheetSize.width,
                  height: sheetSize.height,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(compact ? 4 : 7),
                    border: Border.all(
                      color: AppColors.paperStackStroke,
                      width: 1,
                    ),
                  ),
                ),
              ),
            ),
          Container(
            width: sheetSize.width,
            height: sheetSize.height,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(compact ? 5 : 8),
              border: Border.all(
                color: AppColors.paperStackStroke,
                width: 1,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x161C1917),
                  blurRadius: 8,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: document.isLocked
                ? Container(
                    color: pal.tray,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          LucideIcons.lock,
                          size: compact ? 18 : 26,
                          color: pal.accent,
                        ),
                        if (!compact) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Terkunci',
                            style: AppTheme.jakarta(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: pal.body,
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                : (thumbPath != null
                    ? Image.file(
                        File(thumbPath),
                        fit: BoxFit.cover,
                        cacheWidth: compact ? 140 : 280,
                        filterQuality: FilterQuality.low,
                      )
                    : Center(
                        child: Icon(
                          LucideIcons.fileText,
                          size: compact ? 18 : 26,
                          color: AppColors.mute,
                        ),
                      )),
          ),
        ],
      ),
    );
  }

  Widget _buildCornerBadge(AppPalette pal) {
    if (document.isLocked) {
      return Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: pal.accent,
          shape: BoxShape.circle,
        ),
        child: const Icon(
          LucideIcons.lock,
          size: 14,
          color: Colors.white,
        ),
      );
    }

    if (document.hasSignature) {
      return Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: pal.sage,
          shape: BoxShape.circle,
        ),
        child: const Icon(
          LucideIcons.penTool,
          size: 14.5,
          color: Colors.white,
        ),
      );
    }

    if (document.hasOcr) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: pal.sage,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              LucideIcons.scanText,
              size: 12.5,
              color: Colors.white,
            ),
            const SizedBox(width: 4),
            Text(
              'OCR',
              style: AppTheme.jakarta(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: pal.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: pal.border),
      ),
      child: Text(
        '${document.pageCount} hal',
        style: AppTheme.jakarta(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: pal.ink,
          tabular: true,
        ),
      ),
    );
  }

  Widget _buildSelectCheck(AppPalette pal) {
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: isSelected ? pal.accent : pal.surface.withValues(alpha: 0.92),
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? pal.accent : pal.border,
          width: 1.5,
        ),
      ),
      child: isSelected
          ? const Icon(LucideIcons.check, size: 14, color: Colors.white)
          : null,
    );
  }

  Widget _buildSmartTagPill(String label, AppPalette pal) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: pal.amber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: pal.amber,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.jakarta(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: pal.amberLabel,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
