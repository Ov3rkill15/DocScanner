import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../models/scan_document.dart';

/// A card that can be held and dropped on the card of another document, to merge their pages.
class DraggableDocument extends StatelessWidget {
  final ScanDocument document;

  /// Builds the card, highlighted while another document hovers over it.
  final Widget Function(bool isHovered) buildCard;
  final ValueChanged<ScanDocument> onDropped;

  const DraggableDocument({
    super.key,
    required this.document,
    required this.buildCard,
    required this.onDropped,
  });

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return DragTarget<ScanDocument>(
      onWillAcceptWithDetails: (details) => details.data.id != document.id,
      onAcceptWithDetails: (details) {
        HapticFeedback.mediumImpact();
        onDropped(details.data);
      },
      builder: (context, candidateData, _) {
        final isHovered = candidateData.isNotEmpty;
        final cardWidget = buildCard(isHovered);

        return LongPressDraggable<ScanDocument>(
          data: document,
          delay: const Duration(milliseconds: 340),
          onDragStarted: () => HapticFeedback.selectionClick(),
          feedback: Material(
            color: Colors.transparent,
            child: Container(
              width: 196,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: pal.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: pal.accent, width: 2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x38000000),
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.layers, size: 18, color: pal.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          document.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.jakarta(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: pal.ink,
                          ),
                        ),
                        Text(
                          'Seret ke dokumen tujuan (${document.pageCount} hal)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.jakarta(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: pal.body,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: cardWidget),
          child: cardWidget,
        );
      },
    );
  }
}
