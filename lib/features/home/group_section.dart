import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../models/doc_group.dart';
import '../groups/group_tile.dart';

/// The groups on the home screen, with the button for a new one. This is a sliver.
class GroupSection extends StatelessWidget {
  final List<DocGroup> groups;
  final GroupTree tree;
  final VoidCallback onCreate;
  final ValueChanged<String> onOpen;

  const GroupSection({
    super.key,
    required this.groups,
    required this.tree,
    required this.onCreate,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Grup',
                    style: AppTheme.jakarta(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: pal.ink,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onCreate,
                  child: Text(
                    'Grup baru',
                    style: AppTheme.jakarta(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: pal.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverList.builder(
            itemCount: groups.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: LibraryTile.group(
                groups[i],
                tree,
                onTap: () => onOpen(groups[i].id),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
