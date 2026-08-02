/// Number of rows in a player's grid.
const int kGridRows = 3;

/// Number of columns in a player's grid.
const int kGridColumns = 4;

/// Number of cells in a full player grid.
const int kGridSize = kGridRows * kGridColumns;

/// The cell indices making up column [column], top to bottom.
///
/// Cells are stored row-major, so column `c` is `c`, `c + kGridColumns`,
/// `c + 2 * kGridColumns`.
List<int> columnCellIndices(int column) => [
  for (var row = 0; row < kGridRows; row++) row * kGridColumns + column,
];

/// The column a cell index belongs to.
int columnOfCell(int cellIndex) => cellIndex % kGridColumns;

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

/// A cell discarded by the three-in-a-column rule: three equal face-up
/// values in one column are removed from the grid and score nothing.
///
/// The [value] is retained because those cards are still publicly known and
/// must be subtracted from the belief pool. Physically they end up on the
/// discard pile, but the belief tracker counts them here — so do *not* also
/// list them in [PublicGameState.discardPile] or they'll be double-counted.
final class RemovedGridCell extends GridCell {
  final int value;

  const RemovedGridCell(this.value);
}

/// One player's grid, as observed from the table.
class PlayerGrid {
  final List<GridCell> cells;

  const PlayerGrid({required this.cells});

  /// A grid of [kGridSize] face-down cells, as dealt before any reveals.
  factory PlayerGrid.allHidden() =>
      PlayerGrid(cells: List.filled(kGridSize, const HiddenGridCell()));

  /// True once every cell is face-up or removed — the condition that ends
  /// the round.
  bool get isFullyResolved =>
      cells.every((cell) => cell is! HiddenGridCell);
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

  /// Index into [grids] of the player whose turn it is — the player the
  /// advisor is advising.
  final int currentPlayerIndex;

  const PublicGameState({
    required this.grids,
    this.discardPile = const [],
    this.drawnCard,
    this.currentPlayerIndex = 0,
  });

  /// The current top of the discard pile, or `null` if it's empty.
  int? get discardPileTop => discardPile.isEmpty ? null : discardPile.last;

  int get playerCount => grids.length;

  GridCell cellAt(CellRef cell) =>
      grids[cell.playerIndex].cells[cell.cellIndex];
}
