/// The reference composition of a physical Skyjo deck.
///
/// Maps each card value to the number of copies in a full, unplayed deck.
/// This is the single source of truth for every probability computation in
/// the engine: the belief tracker derives posteriors over hidden cells by
/// subtracting observed cards from this multiset.
///
/// Different printings/editions have occasionally been reported to differ.
/// If the physical copy at the table doesn't match, edit this map — nothing
/// else in the engine hard-codes deck contents.
const Map<int, int> kReferenceDeckComposition = {
  -2: 5,
  -1: 10,
  0: 15,
  1: 10,
  2: 10,
  3: 10,
  4: 10,
  5: 10,
  6: 10,
  7: 10,
  8: 10,
  9: 10,
  10: 10,
  11: 10,
  12: 10,
};

/// Total number of cards in a full deck, derived from
/// [kReferenceDeckComposition].
int get referenceDeckSize =>
    kReferenceDeckComposition.values.fold(0, (sum, count) => sum + count);
