import 'dart:math';

import 'game_state.dart';

/// One determinized assignment of every card the player cannot see.
///
/// [gridValues] holds a concrete value for every cell of every grid — the
/// face-up ones as observed at the table, the face-down ones sampled — and
/// [drawPile] is whatever the deal left over, in the order it will come off
/// the deck.
class DeterminizedWorld {
  final List<List<int>> gridValues;
  final List<int> drawPile;

  const DeterminizedWorld({required this.gridValues, required this.drawPile});
}

/// Every face-down cell in [state], in grid order.
List<CellRef> hiddenCellRefs(PublicGameState state) => [
  for (var p = 0; p < state.grids.length; p++)
    for (var c = 0; c < state.grids[p].cells.length; c++)
      if (state.grids[p].cells[c] is HiddenGridCell)
        (playerIndex: p, cellIndex: c),
];

/// Deals [pool] out to [hiddenCells]; whatever is left over is the draw
/// pile, in order.
///
/// [pool] is the belief state's remaining-card multiset flattened
/// (`BeliefState.remainingCards.toFlatList()`). Undrawn deck cards and
/// face-down grid cells are indistinguishable from one another, so a single
/// shuffle assigns both — which is exactly the exchangeability argument the
/// belief state rests on.
///
/// [hiddenCells] must be [hiddenCellRefs] of the same [state]; it is passed
/// in rather than recomputed because a search samples thousands of worlds
/// from one unchanging state.
DeterminizedWorld sampleDeterminizedWorld({
  required PublicGameState state,
  required List<int> pool,
  required List<CellRef> hiddenCells,
  required Random random,
}) {
  final shuffled = List<int>.of(pool)..shuffle(random);
  final gridValues = [
    for (final grid in state.grids)
      [
        for (final cell in grid.cells)
          switch (cell) {
            HiddenGridCell() => 0,
            RevealedGridCell(:final value) => value,
            RemovedGridCell(:final value) => value,
          },
      ],
  ];

  var cursor = 0;
  for (final ref in hiddenCells) {
    gridValues[ref.playerIndex][ref.cellIndex] = shuffled[cursor++];
  }
  return DeterminizedWorld(
    gridValues: gridValues,
    drawPile: shuffled.sublist(cursor),
  );
}
