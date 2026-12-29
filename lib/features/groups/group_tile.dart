import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/doc_group.dart';
import '../../models/scan_document.dart';

/// A card with a small picture, a name and one line about it.
class LibraryTile extends StatelessWidget {
  final Widget? picture;
  final IconData icon;

  /// The number of a person in their group.
  final int? number;
  final String title;
  final String subtitle;
  final bool isDimmed;

  /// Whether [subtitle] says that something should be looked at.
  final bool isWarning;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  const LibraryTile({
    super.key,
    this.picture,
    required this.icon,
    this.number,
    required this.title,
    required this.subtitle,
    this.isDimmed = false,
    this.isWarning = false,
    required this.onTap,
    this.onMore,
  });

  LibraryTile.group(
    DocGroup group,
    GroupTree tree, {
    super.key,
    required this.onTap,
    this.onMore,
  }) : picture = null,
       icon = LucideIcons.folder,
       number = null,
       title = group.name,
       subtitle = _groupStatus(group, tree),
       isDimmed = false,
       isWarning = false;

  LibraryTile.person(
    Person person, {
    super.key,
    bool showsNumber = true,
    int? usualPages,
    required this.onTap,
    this.onMore,
  }) : picture = _thumbnail(person.document),
       icon = person.document?.isLocked ?? false
           ? LucideIcons.lock
           : LucideIcons.fileText,
       number = showsNumber ? person.number : null,
       title = person.name,
       subtitle = [
         if (person.document case final document?)
           '${document.pageCount} lembar'
         else
           person.isAbsent ? 'Tidak hadir' : 'Belum discan',
         ..._warnings(person.document, usualPages),
       ].join(', '),
       isWarning = _warnings(person.document, usualPages).isNotEmpty,
       isDimmed = person.document == null;

  static List<String> _warnings(ScanDocument? document, int? usualPages) {
    if (document == null) return const [];
    return [
      if (usualPages != null && usualPages != document.pageCount)
        'biasanya $usualPages',
      ...document.issueNotes,
    ];
  }

  static String _groupStatus(DocGroup group, GroupTree tree) {
    final groups = tree.inside(group.id).length;
    final documents = tree.countDocuments(group.id);
    final scanned = documents == 0
        ? 'belum ada yang discan'
        : '$documents sudah discan';
    if (groups > 0) return '$groups grup, $scanned';
    return '${scanned[0].toUpperCase()}${scanned.substring(1)}';
  }

  static Widget? _thumbnail(ScanDocument? document) {
    final path = document?.displayThumbnail;
    if (path == null || document!.isLocked) return null;
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: 130,
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return Material(
      color: pal.surface,
      borderRadius: AppRadius.cardRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMore,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
          child: Row(
            children: [
              if (number != null)
                Container(
                  constraints: const BoxConstraints(minWidth: 22),
                  margin: const EdgeInsets.only(right: 10),
                  child: Text(
                    '$number',
                    textAlign: TextAlign.center,
                    style: AppTheme.jakarta(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: isDimmed ? pal.mute : pal.body,
                      tabular: true,
                    ),
                  ),
                ),
              Container(
                width: 42,
                height: 52,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: pal.tray,
                  borderRadius: BorderRadius.circular(8),
                ),
                child:
                    picture ??
                    Icon(icon, size: 19, color: isDimmed ? pal.mute : pal.ink),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.jakarta(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: isDimmed ? pal.body : pal.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.jakarta(
                        fontSize: 12.5,
                        color: isWarning ? pal.amberLabel : pal.body,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
              if (onMore != null)
                IconButton(
                  tooltip: 'Opsi $title',
                  onPressed: onMore,
                  icon: Icon(LucideIcons.ellipsis, size: 19, color: pal.body),
                )
              else
                const SizedBox(width: 10, height: 48),
            ],
          ),
        ),
      ),
    );
  }
}
