/// A single cell in a player's grid.
sealed class GridCell {
  const GridCell();
}

/// A cell whose value has not been revealed yet — to anyone, including the
/// player it belongs to.
final class HiddenGridCell extends GridCell {
  const HiddenGridCell();
}

/// A cell whose value is publicly known, because it has been flipped
/// face-up at the table.
final class RevealedGridCell extends GridCell {
  final int value;

  const RevealedGridCell(this.value);
}

/// One player's grid, as observed from the table.
class PlayerGrid {
  final List<GridCell> cells;

  const PlayerGrid({required this.cells});
}

/// Identifies a single cell within [PublicGameState.grids].
typedef CellRef = ({int playerIndex, int cellIndex});

/// Everything about the game that is currently public: every grid as
/// observed at the table, the full discard pile history, and the card just
/// drawn (if any), before it has been placed or discarded.
///
/// This is the input the belief tracker consumes — it holds no hidden
/// information itself, only what a player sitting at the table can see.
class PublicGameState {
  final List<PlayerGrid> grids;

  /// The discard pile in the order cards were placed; the last entry is the
  /// current top of the pile. Every card here remains publicly known even
  /// once buried under later discards.
  final List<int> discardPile;

  /// The card the current player has just drawn and not yet placed, if any.
  final int? drawnCard;

  const PublicGameState({
    required this.grids,
    this.discardPile = const [],
    this.drawnCard,
  });

  /// The current top of the discard pile, or `null` if it's empty.
  int? get discardPileTop => discardPile.isEmpty ? null : discardPile.last;

  GridCell cellAt(CellRef cell) =>
      grids[cell.playerIndex].cells[cell.cellIndex];
}
