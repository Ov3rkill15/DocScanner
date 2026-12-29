import 'package:flutter/material.dart';

import '../../models/scan_document.dart';

/// The cards of [documents], in two columns or below each other, with room for the dock under them.
/// This is a sliver.
class DocumentCards extends StatelessWidget {
  final List<ScanDocument> documents;
  final bool isGrid;
  final Widget Function(ScanDocument document) buildCard;

  const DocumentCards({
    super.key,
    required this.documents,
    required this.isGrid,
    required this.buildCard,
  });

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 140),
    sliver: isGrid
        ? SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              mainAxisExtent: 282,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, i) => buildCard(documents[i]),
              childCount: documents.length,
            ),
          )
        : SliverList.separated(
            itemCount: documents.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) => buildCard(documents[i]),
          ),
  );
}
