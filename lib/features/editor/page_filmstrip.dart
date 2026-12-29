import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import '../../widgets/motion.dart';
import 'editor_controller.dart';
import 'page_thumbnail.dart';

/// All pages in a row, which can be tapped, held and moved, with a button to add more.
class PageFilmstrip extends StatefulWidget {
  final EditorController controller;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  const PageFilmstrip({
    super.key,
    required this.controller,
    required this.onSelect,
    required this.onAdd,
  });

  @override
  State<PageFilmstrip> createState() => _PageFilmstripState();
}

class _PageFilmstripState extends State<PageFilmstrip> {
  /// Width of a page with the gap after it.
  static const _step = 54.0;

  final ScrollController _scroll = ScrollController();
  double _finger = 0;
  double _start = 0;

  /// Where the held page came from; null while none is held.
  int? _from;
  int _place = 0;

  EditorController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    if (_controller.currentIndex == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(
        math.min(
          (_controller.currentIndex - 1) * _step,
          _scroll.position.maxScrollExtent,
        ),
      );
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _pickUp(int index) {
    HapticFeedback.mediumImpact();
    _from = index;
    _place = index;
    _start = _finger + _scroll.offset;
  }

  /// One tick for every place the held page passes.
  void _feelPlaces(double finger) {
    _finger = finger;
    final from = _from;
    if (from == null) return;
    final moved = finger + _scroll.offset - _start;
    final place = (from + (moved / _step).round()).clamp(
      0,
      _controller.pages.length - 1,
    );
    if (place == _place) return;
    _place = place;
    HapticFeedback.selectionClick();
  }

  void _drop() {
    _from = null;
    HapticFeedback.lightImpact();
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final pages = _controller.pages;
    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Listener(
                onPointerDown: (event) => _finger = event.position.dx,
                onPointerMove: (event) => _feelPlaces(event.position.dx),
                child: ReorderableListView.builder(
                  scrollController: _scroll,
                  scrollDirection: Axis.horizontal,
                  buildDefaultDragHandles: true,
                  proxyDecorator: (child, _, _) =>
                      Material(color: Colors.transparent, child: child),
                  onReorderStart: _pickUp,
                  onReorderEnd: (_) => _drop(),
                  onReorderItem: _controller.reorderPagesTarget,
                  itemCount: pages.length,
                  itemBuilder: (context, idx) {
                    final page = pages[idx];
                    final isActive = idx == _controller.currentIndex;
                    return Padding(
                      key: ValueKey('filmstrip_${page.id}'),
                      padding: const EdgeInsets.only(
                        right: 8,
                        top: 4,
                        bottom: 4,
                      ),
                      child: GestureDetector(
                        onTap: () => widget.onSelect(idx),
                        child: AnimatedOpacity(
                          duration: motionTime(context, 140),
                          opacity: isActive || page.issue != null ? 1 : 0.62,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: pal.canvas,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: isActive
                                    ? pal.accent
                                    : page.issue != null
                                    ? pal.amber
                                    : pal.border,
                                width: isActive || page.issue != null ? 2 : 1,
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: SizedBox(
                                width: 40,
                                height: 52,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    PageThumbnail(_controller, page),
                                    if (page.issue != null)
                                      Positioned(
                                        left: 3,
                                        top: 3,
                                        child: Icon(
                                          LucideIcons.triangleAlert,
                                          size: 13,
                                          color: pal.amberLabel,
                                          shadows: [
                                            Shadow(
                                              color: pal.canvas,
                                              blurRadius: 3,
                                            ),
                                          ],
                                          semanticLabel: page.issue,
                                        ),
                                      ),
                                    Positioned(
                                      right: 2,
                                      bottom: 2,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.75,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          '${idx + 1}',
                                          style: AppTheme.jakarta(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                            tabular: true,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 6),
            Semantics(
              button: true,
              label: 'Tambah halaman baru',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onAdd,
                child: SizedBox(
                  width: 48,
                  height: 60,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: pal.track,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: SizedBox(
                        width: 40,
                        height: 54,
                        child: Center(
                          child: Icon(
                            LucideIcons.plus,
                            size: 18,
                            color: pal.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // The marked pages need the room more than the hint does.
            if (pages.length > 1 &&
                pages.every((page) => page.issue == null) &&
                MediaQuery.textScalerOf(context).scale(120) + 250 <
                    MediaQuery.sizeOf(context).width) ...[
              const SizedBox(width: 8),
              Text(
                'Seret untuk urutkan',
                style: AppTheme.jakarta(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: pal.mute,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
