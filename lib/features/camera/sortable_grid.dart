import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

/// A grid whose items are held and dragged into another order. The others make room at once, and
/// every place passed is felt.
class SortableGrid extends StatefulWidget {
  final int itemCount;

  /// Stays with an item wherever it moves.
  final String Function(int index) keyOf;
  final IndexedWidgetBuilder itemBuilder;
  final void Function(int from, int to) onMove;
  final double maxItemWidth;
  final double spacing;
  final double childAspectRatio;
  final EdgeInsets padding;

  const SortableGrid({
    super.key,
    required this.itemCount,
    required this.keyOf,
    required this.itemBuilder,
    required this.onMove,
    required this.maxItemWidth,
    required this.spacing,
    required this.childAspectRatio,
    required this.padding,
  });

  @override
  State<SortableGrid> createState() => _SortableGridState();
}

class _SortableGridState extends State<SortableGrid> {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _grid = GlobalKey();
  late _Cells _cells;
  EdgeDraggingAutoScroller? _edgeScroller;
  String? _held;
  Offset _finger = Offset.zero;

  @override
  void dispose() {
    _edgeScroller?.stopAutoScroll();
    _scroll.dispose();
    super.dispose();
  }

  int? _indexOf(String key) {
    for (var i = 0; i < widget.itemCount; i++) {
      if (widget.keyOf(i) == key) return i;
    }
    return null;
  }

  void _start(String key, BuildContext tile) {
    HapticFeedback.mediumImpact();
    setState(() => _held = key);
    _edgeScroller = EdgeDraggingAutoScroller(
      Scrollable.of(tile),
      onScrollViewScrolled: _moveToFinger,
      velocityScalar: 20,
    );
  }

  void _drag(Offset finger) {
    _finger = finger;
    _moveToFinger();
    _edgeScroller?.startAutoScrollIfNecessary(
      Rect.fromCenter(center: finger, width: 1, height: _cells.height * 0.6),
    );
  }

  /// Goes by the cell below the finger, not by the items, which are still sliding.
  void _moveToFinger() {
    final held = _held;
    final box = _grid.currentContext?.findRenderObject() as RenderBox?;
    if (held == null || box == null) return;
    final place =
        box.globalToLocal(_finger) +
        Offset(-widget.padding.left, _scroll.offset - widget.padding.top);
    final from = _indexOf(held);
    final to = _cells.indexAt(place).clamp(0, widget.itemCount - 1);
    if (from == null || from == to) return;
    HapticFeedback.selectionClick();
    widget.onMove(from, to);
  }

  void _drop() {
    HapticFeedback.lightImpact();
    _edgeScroller?.stopAutoScroll();
    _edgeScroller = null;
    if (mounted) setState(() => _held = null);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _cells = _Cells(
          constraints.maxWidth - widget.padding.horizontal,
          widget.maxItemWidth,
          widget.spacing,
          widget.childAspectRatio,
        );
        return GridView.builder(
          key: _grid,
          controller: _scroll,
          padding: widget.padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _cells.columns,
            mainAxisSpacing: widget.spacing,
            crossAxisSpacing: widget.spacing,
            childAspectRatio: widget.childAspectRatio,
          ),
          itemCount: widget.itemCount,
          findChildIndexCallback: (key) =>
              _indexOf((key as ValueKey<String>).value),
          itemBuilder: (context, index) {
            final key = widget.keyOf(index);
            return _SortableTile(
              key: ValueKey(key),
              index: index,
              count: widget.itemCount,
              cells: _cells,
              held: _held == key,
              onStart: (tile) => _start(key, tile),
              onDrag: _drag,
              onDrop: _drop,
              onMove: widget.onMove,
              child: widget.itemBuilder(context, index),
            );
          },
        );
      },
    );
  }
}

/// Where the cells of the grid lie.
class _Cells {
  final double spacing;
  final int columns;
  final double width;
  final double height;

  const _Cells._(this.spacing, this.columns, this.width, this.height);

  factory _Cells(
    double available,
    double maxWidth,
    double spacing,
    double aspectRatio,
  ) {
    final columns = (available / (maxWidth + spacing))
        .ceil()
        .clamp(1, 100)
        .toInt();
    final width = (available - spacing * (columns - 1)) / columns;
    return _Cells._(spacing, columns, width, width / aspectRatio);
  }

  Offset placeOf(int index) => Offset(
    index % columns * (width + spacing),
    index ~/ columns * (height + spacing),
  );

  int indexAt(Offset place) {
    final column = (place.dx / (width + spacing)).floor().clamp(0, columns - 1);
    return (place.dy / (height + spacing)).floor() * columns + column;
  }
}

class _SortableTile extends StatefulWidget {
  final int index;
  final int count;
  final _Cells cells;
  final bool held;
  final ValueChanged<BuildContext> onStart;
  final ValueChanged<Offset> onDrag;
  final VoidCallback onDrop;
  final void Function(int from, int to) onMove;
  final Widget child;

  const _SortableTile({
    super.key,
    required this.index,
    required this.count,
    required this.cells,
    required this.held,
    required this.onStart,
    required this.onDrag,
    required this.onDrop,
    required this.onMove,
    required this.child,
  });

  @override
  State<_SortableTile> createState() => _SortableTileState();
}

class _SortableTileState extends State<_SortableTile>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  late final AnimationController _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );
  Offset _from = Offset.zero;

  /// The drag ends with its item, so that has to outlive being scrolled away.
  @override
  bool get wantKeepAlive => widget.held;

  Offset get _offset =>
      _from * (1 - Curves.easeOutCubic.transform(_slide.value));

  @override
  void didUpdateWidget(_SortableTile old) {
    super.didUpdateWidget(old);
    if (old.held != widget.held) updateKeepAlive();
    if (old.index == widget.index) return;
    _from =
        _offset +
        old.cells.placeOf(old.index) -
        widget.cells.placeOf(widget.index);
    if (MediaQuery.disableAnimationsOf(context)) {
      _slide.value = 1;
    } else {
      _slide.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final index = widget.index;
    return Semantics(
      customSemanticsActions: {
        if (index > 0)
          const CustomSemanticsAction(label: 'Pindah ke depan'): () =>
              widget.onMove(index, index - 1),
        if (index < widget.count - 1)
          const CustomSemanticsAction(label: 'Pindah ke belakang'): () =>
              widget.onMove(index, index + 1),
      },
      child: AnimatedBuilder(
        animation: _slide,
        builder: (_, child) =>
            Transform.translate(offset: _offset, child: child),
        child: LongPressDraggable<int>(
          data: index,
          delay: const Duration(milliseconds: 300),
          maxSimultaneousDrags: widget.count > 1 ? 1 : 0,
          hapticFeedbackOnStart: false,
          onDragStarted: () => widget.onStart(context),
          onDragUpdate: (details) => widget.onDrag(details.globalPosition),
          onDragEnd: (_) => widget.onDrop(),
          feedback: SizedBox(
            width: widget.cells.width,
            height: widget.cells.height,
            child: Material(
              type: MaterialType.transparency,
              child: Transform.scale(scale: 1.04, child: widget.child),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: widget.child),
          child: widget.child,
        ),
      ),
    );
  }
}
