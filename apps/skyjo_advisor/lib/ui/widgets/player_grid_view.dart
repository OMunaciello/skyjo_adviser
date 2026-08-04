import 'package:flutter/material.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

import '../card_palette.dart';

/// A player's 3×4 grid, tappable cell by cell.
///
/// Used at two sizes: full size for the user's own grid, compact for the
/// opponent strip. Both are the same widget so a cell looks and behaves the
/// same wherever it appears.
class PlayerGridView extends StatelessWidget {
  const PlayerGridView({
    super.key,
    required this.grid,
    this.cellExtent = 56,
    this.highlightedCells = const {},
    this.isCellEnabled,
    this.onTapCell,
    this.onLongPressCell,
  });

  final PlayerGrid grid;

  /// Width of one cell in logical pixels; height is derived from it.
  final double cellExtent;

  /// Cells drawn with the recommendation outline. Usually one, but the deal
  /// recommends a pair.
  final Set<int> highlightedCells;

  /// Which cells may be tapped right now. Cells that fail this are dimmed
  /// so an armed turn shape visibly narrows the target choices.
  final bool Function(int index)? isCellEnabled;

  final void Function(int index)? onTapCell;
  final void Function(int index)? onLongPressCell;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var row = 0; row < kGridRows; row++)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var column = 0; column < kGridColumns; column++)
                _buildCell(context, row * kGridColumns + column),
            ],
          ),
      ],
    );
  }

  Widget _buildCell(BuildContext context, int index) {
    final cell = grid.cells[index];
    final enabled = isCellEnabled?.call(index) ?? true;
    final highlighted = highlightedCells.contains(index);
    final gap = cellExtent * 0.06;

    final (background, foreground, label) = switch (cell) {
      HiddenGridCell() => (kHiddenCellColor, Colors.white70, '?'),
      RevealedGridCell(:final value) => (
        skyjoCardColor(value),
        skyjoCardTextColor(value),
        '$value',
      ),
      RemovedGridCell(:final value) => (
        kHiddenCellColor.withValues(alpha: 0.25),
        Colors.white38,
        '$value',
      ),
    };

    final tappable = enabled && (onTapCell != null || onLongPressCell != null);

    return Padding(
      padding: EdgeInsets.all(gap),
      child: Opacity(
        opacity: enabled ? 1 : 0.3,
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(cellExtent * 0.14),
          child: InkWell(
            onTap: tappable ? () => onTapCell?.call(index) : null,
            onLongPress: tappable ? () => onLongPressCell?.call(index) : null,
            borderRadius: BorderRadius.circular(cellExtent * 0.14),
            child: Container(
              width: cellExtent,
              height: cellExtent * 1.2,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(cellExtent * 0.14),
                border: highlighted
                    ? Border.all(
                        color: Theme.of(context).colorScheme.onSurface,
                        width: cellExtent * 0.07,
                      )
                    : null,
              ),
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    color: foreground,
                    fontSize: cellExtent * 0.42,
                    fontWeight: FontWeight.w700,
                    decoration: cell is RemovedGridCell
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
