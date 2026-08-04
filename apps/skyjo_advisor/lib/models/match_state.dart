import 'package:flutter/foundation.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

import 'seat.dart';
import 'turn_entry.dart';

/// The live table state the user is entering, and the only thing that
/// mutates while a match is under way.
///
/// Holds the working copy of every grid plus the discard pile, and rebuilds
/// an immutable [PublicGameState] on demand for the engine. All mutation
/// goes through [_mutate], which snapshots for undo and notifies listeners.
///
/// Two invariants are maintained automatically rather than being left to
/// the user, because both are easy to get wrong by hand and both corrupt
/// the belief state when wrong:
///
/// * **Discard-pile bookkeeping.** [BeliefState] subtracts the *entire*
///   [PublicGameState.discardPile] history from the card pool, not just its
///   top card. A card taken off the pile therefore has to be removed from
///   the list, or it is counted twice — once as a face-up grid cell and
///   again as a discard. [applyTurn] handles both sides of every swap.
/// * **Three-in-a-column removal.** Three equal face-up values in one
///   column leave the grid and go to the discard pile. [_settle] detects
///   this after every change and records it the way [RemovedGridCell]'s
///   documentation requires: cells become removed, and all three values are
///   appended to the discard pile so they are subtracted exactly once.
class MatchState extends ChangeNotifier {
  /// The user's own seat. Fixed at 0 so "my grid" is unambiguous
  /// everywhere in the UI.
  static const int myIndex = 0;

  /// How many undo steps are retained.
  static const int _maxUndoDepth = 60;

  List<Seat> _seats;
  List<List<GridCell>> _grids;
  List<int> _discardPile;
  int? _drawnCard;
  int _currentPlayerIndex;
  int? _roundCloserIndex;
  int _turnsSinceClose;
  int _roundNumber;
  int _turnsPlayed;
  bool _startPlayerSetByHand;

  final List<_Snapshot> _undoStack = [];

  MatchState({required List<Seat> seats})
    : assert(seats.length >= 2, 'a match needs at least two players'),
      _seats = List.unmodifiable(seats),
      _grids = _freshGrids(seats.length),
      _discardPile = [],
      _currentPlayerIndex = myIndex,
      _turnsSinceClose = 0,
      _roundNumber = 1,
      _turnsPlayed = 0,
      _startPlayerSetByHand = false;

  static List<List<GridCell>> _freshGrids(int playerCount) => [
    for (var p = 0; p < playerCount; p++)
      List<GridCell>.filled(kGridSize, const HiddenGridCell()),
  ];

  List<Seat> get seats => _seats;
  int get playerCount => _seats.length;
  List<int> get discardPile => List.unmodifiable(_discardPile);
  int? get discardTop => _discardPile.isEmpty ? null : _discardPile.last;
  int? get drawnCard => _drawnCard;
  int get currentPlayerIndex => _currentPlayerIndex;
  int? get roundCloserIndex => _roundCloserIndex;
  int get roundNumber => _roundNumber;
  bool get isMyTurn => _currentPlayerIndex == myIndex;
  bool get canUndo => _undoStack.isNotEmpty;

  PlayerGrid gridOf(int playerIndex) =>
      PlayerGrid(cells: List.unmodifiable(_grids[playerIndex]));

  /// The immutable snapshot the engine consumes, from the seat on turn.
  PublicGameState get publicState => publicStateFor(_currentPlayerIndex);

  /// The same snapshot, but asking on behalf of [playerIndex].
  ///
  /// Deal-time advice needs this: it is about the user's own grid whoever is
  /// nominally on turn, and during the deal nobody is really on turn at all.
  PublicGameState publicStateFor(int playerIndex) => PublicGameState(
    grids: [for (var p = 0; p < playerCount; p++) gridOf(p)],
    discardPile: List.unmodifiable(_discardPile),
    drawnCard: _drawnCard,
    currentPlayerIndex: playerIndex,
    roundCloserIndex: _roundCloserIndex,
  );

  /// How many more turns will be taken before the round ends, once someone
  /// has closed it. `null` while nobody has closed.
  int? get finalLapTurnsRemaining {
    if (_roundCloserIndex == null) return null;
    final remaining = playerCount - 1 - _turnsSinceClose;
    return remaining < 0 ? 0 : remaining;
  }

  bool get isRoundOver => finalLapTurnsRemaining == 0;

  // ---------------------------------------------------------------- the deal

  /// How many cells [playerIndex] still has to turn face up before play
  /// starts.
  int openingFlipsRemainingFor(int playerIndex) =>
      openingFlipsRemaining(gridOf(playerIndex));

  /// Cells the user still owes. While this is non-zero the advisor's job is
  /// to recommend *which* cards to turn over, not what move to make.
  bool get awaitingMyOpeningFlips =>
      _turnsPlayed == 0 && openingFlipsRemainingFor(myIndex) > 0;

  /// Whether the round is still being dealt: nobody has taken a turn and
  /// somebody at the table still has cards to turn face up.
  ///
  /// Stays true after the user has flipped, while the opponents' cards are
  /// still being entered. Those cards are free information the belief state
  /// wants, so the screen keeps asking for them — but it does not block, and
  /// the first logged turn ends the deal either way.
  bool get isOpeningPhase {
    if (_turnsPlayed > 0) return false;
    for (var p = 0; p < playerCount; p++) {
      if (openingFlipsRemainingFor(p) > 0) return true;
    }
    return false;
  }

  /// Whether every cell of [playerIndex]'s grid is accounted for.
  bool isFullyResolved(int playerIndex) =>
      _grids[playerIndex].every((cell) => cell is! HiddenGridCell);

  /// Total of the face-up cells in [playerIndex]'s grid. Removed cells
  /// score nothing, hidden cells are not counted.
  int visibleScoreOf(int playerIndex) => _grids[playerIndex]
      .whereType<RevealedGridCell>()
      .fold(0, (sum, cell) => sum + cell.value);

  int hiddenCountOf(int playerIndex) =>
      _grids[playerIndex].whereType<HiddenGridCell>().length;

  /// A human-readable reason the entered state is impossible, or `null` if
  /// it is consistent with [kReferenceDeckComposition].
  ///
  /// Surfacing this matters because the user types every card by hand: a
  /// mistyped value that overflows the deck would otherwise make the engine
  /// throw with no explanation of which entry was wrong.
  String? get consistencyError {
    try {
      BeliefState.fromPublicGameState(publicState);
      return null;
    } on StateError catch (e) {
      return e.message;
    }
  }

  // ---------------------------------------------------------------- turns

  /// Applies a completed [TurnEntry], propagating the discard pile,
  /// resolving column removals, and advancing to the next player.
  void applyTurn(TurnEntry entry) {
    final index = entry.cellIndex;
    if (index == null) {
      throw ArgumentError('Cannot apply a turn with no target cell.');
    }
    final player = entry.playerIndex;
    final before = _grids[player][index];

    // A face-up cell's outgoing value is already known; only a face-down
    // one has to be read off the discard pile by the user.
    final outflow = switch (before) {
      RevealedGridCell(:final value) => value,
      _ => entry.outflowValue,
    };

    _mutate(() {
      switch (entry.shape) {
        case TurnShape.tookDiscard:
          if (_discardPile.isEmpty) {
            throw StateError('The discard pile is empty; nothing to take.');
          }
          if (outflow == null) {
            throw ArgumentError('Missing the card that came out of the cell.');
          }
          final taken = _discardPile.removeLast();
          _grids[player][index] = RevealedGridCell(taken);
          _discardPile.add(outflow);
        case TurnShape.drewAndKept:
          if (outflow == null) {
            throw ArgumentError('Missing the card that came out of the cell.');
          }
          _grids[player][index] = RevealedGridCell(entry.keptValue!);
          _discardPile.add(outflow);
        case TurnShape.drewAndDiscarded:
          _grids[player][index] = RevealedGridCell(entry.revealedValue!);
          _discardPile.add(entry.discardedValue!);
      }

      _drawnCard = null;
      final closedBefore = _roundCloserIndex != null;
      _settle(player);
      if (closedBefore) _turnsSinceClose++;
      _turnsPlayed++;
      _currentPlayerIndex = (_currentPlayerIndex + 1) % playerCount;
    });
  }

  /// Records the card the user just drew from the deck, so the engine can
  /// switch to the second decision point (swap vs. discard-and-flip).
  void setDrawnCard(int? value) => _mutate(() => _drawnCard = value);

  /// Skips the current player without changing any cards — for a turn the
  /// user missed or could not read.
  void skipTurn() => _mutate(() {
    final closedBefore = _roundCloserIndex != null;
    if (closedBefore) _turnsSinceClose++;
    _turnsPlayed++;
    _currentPlayerIndex = (_currentPlayerIndex + 1) % playerCount;
  });

  // ------------------------------------------------------- direct editing

  /// Sets a cell outright, with no discard-pile side effects.
  ///
  /// The escape hatch behind a long-press: for correcting a mis-entry, or
  /// for entering the two cards each player flips face-up during the deal.
  void editCell(int playerIndex, int cellIndex, GridCell cell) => _mutate(() {
    _grids[playerIndex][cellIndex] = cell;
    _settle(playerIndex);
    _applyOpeningStartPlayer();
  });

  /// Appends a card to the discard pile by hand.
  void pushDiscard(int value) => _mutate(() => _discardPile.add(value));

  /// Removes the top of the discard pile, for undoing a mis-entry.
  void popDiscard() => _mutate(() {
    if (_discardPile.isNotEmpty) _discardPile.removeLast();
  });

  /// Overrides who ended the round.
  ///
  /// Normally detected automatically, but the engine's own documentation
  /// notes it cannot be re-derived from the cards once a second grid fills
  /// up — and only the closer takes the doubling penalty — so it has to be
  /// correctable by hand.
  void setRoundCloser(int? playerIndex) =>
      _mutate(() => _roundCloserIndex = playerIndex);

  /// Names the player on turn by hand.
  ///
  /// Also pins the starting player for the rest of the deal: an explicit
  /// choice should survive the next card being entered, and the tie-break
  /// [openingStartPlayer] applies is only a convention the user may want to
  /// overrule.
  void setCurrentPlayer(int playerIndex) => _mutate(() {
    _currentPlayerIndex = playerIndex;
    if (_turnsPlayed == 0) _startPlayerSetByHand = true;
  });

  /// Clears the table for the next round, keeping the seats.
  ///
  /// Who starts is left open rather than rotated: it is decided by the deal,
  /// once every player's two face-up cards have been entered.
  void startNextRound() => _mutate(() {
    _grids = _freshGrids(playerCount);
    _discardPile = [];
    _drawnCard = null;
    _roundCloserIndex = null;
    _turnsSinceClose = 0;
    _roundNumber++;
    _turnsPlayed = 0;
    _startPlayerSetByHand = false;
    _currentPlayerIndex = myIndex;
  });

  void undo() {
    if (_undoStack.isEmpty) return;
    _restore(_undoStack.removeLast());
    notifyListeners();
  }

  // ------------------------------------------------------------ internals

  /// Applies the consequences of a grid change: column removal first, then
  /// round-close detection (removing a column can itself resolve a grid).
  void _settle(int playerIndex) {
    _removeCompletedColumns(playerIndex);
    if (_roundCloserIndex == null && isFullyResolved(playerIndex)) {
      _roundCloserIndex = playerIndex;
      _turnsSinceClose = 0;
    }
  }

  /// Hands the round to whoever won the deal, once every grid has its two
  /// cards face up: highest total starts.
  ///
  /// This is the rule the app used to get wrong by rotating the starter
  /// round by round. Skipped once a turn has been logged — by then the
  /// question is settled — and once the user has named a starter by hand.
  void _applyOpeningStartPlayer() {
    if (_turnsPlayed > 0 || _startPlayerSetByHand) return;
    final starter = openingStartPlayer([
      for (var p = 0; p < playerCount; p++) gridOf(p),
    ]);
    if (starter != null) _currentPlayerIndex = starter;
  }

  void _removeCompletedColumns(int playerIndex) {
    final cells = _grids[playerIndex];
    for (var column = 0; column < kGridColumns; column++) {
      final indices = columnCellIndices(column);
      final values = <int>[];
      for (final i in indices) {
        final cell = cells[i];
        if (cell is! RevealedGridCell) break;
        values.add(cell.value);
      }
      if (values.length != indices.length) continue;
      if (values.toSet().length != 1) continue;

      for (final i in indices) {
        cells[i] = RemovedGridCell(values.first);
      }
      // Removed cards physically go to the discard pile, and the belief
      // tracker counts them there rather than in the grid.
      _discardPile.addAll(values);
    }
  }

  void _mutate(void Function() body) {
    final snapshot = _snapshot();
    body();
    _undoStack.add(snapshot);
    if (_undoStack.length > _maxUndoDepth) _undoStack.removeAt(0);
    notifyListeners();
  }

  _Snapshot _snapshot() => _Snapshot(
    grids: [for (final grid in _grids) List<GridCell>.of(grid)],
    discardPile: List<int>.of(_discardPile),
    drawnCard: _drawnCard,
    currentPlayerIndex: _currentPlayerIndex,
    roundCloserIndex: _roundCloserIndex,
    turnsSinceClose: _turnsSinceClose,
    roundNumber: _roundNumber,
    turnsPlayed: _turnsPlayed,
    startPlayerSetByHand: _startPlayerSetByHand,
  );

  void _restore(_Snapshot s) {
    _grids = [for (final grid in s.grids) List<GridCell>.of(grid)];
    _discardPile = List<int>.of(s.discardPile);
    _drawnCard = s.drawnCard;
    _currentPlayerIndex = s.currentPlayerIndex;
    _roundCloserIndex = s.roundCloserIndex;
    _turnsSinceClose = s.turnsSinceClose;
    _roundNumber = s.roundNumber;
    _turnsPlayed = s.turnsPlayed;
    _startPlayerSetByHand = s.startPlayerSetByHand;
  }

  // ------------------------------------------------------- serialization

  Map<String, Object?> toJson() => {
    'seats': [for (final seat in _seats) seat.toJson()],
    'grids': [
      for (final grid in _grids) [for (final cell in grid) _cellToJson(cell)],
    ],
    'discardPile': _discardPile,
    'drawnCard': _drawnCard,
    'currentPlayerIndex': _currentPlayerIndex,
    'roundCloserIndex': _roundCloserIndex,
    'turnsSinceClose': _turnsSinceClose,
    'roundNumber': _roundNumber,
    'turnsPlayed': _turnsPlayed,
    'startPlayerSetByHand': _startPlayerSetByHand,
  };

  factory MatchState.fromJson(Map<String, Object?> json) {
    final seats = [
      for (final seat in json['seats'] as List<Object?>)
        Seat.fromJson((seat as Map<Object?, Object?>).cast<String, Object?>()),
    ];
    final state = MatchState(seats: seats);
    final grids = json['grids'] as List<Object?>;
    state._grids = [
      for (final grid in grids)
        [for (final cell in grid as List<Object?>) _cellFromJson(cell)],
    ];
    state._discardPile = [
      for (final value in json['discardPile'] as List<Object?>) value as int,
    ];
    state._drawnCard = json['drawnCard'] as int?;
    state._currentPlayerIndex = json['currentPlayerIndex'] as int? ?? 0;
    state._roundCloserIndex = json['roundCloserIndex'] as int?;
    state._turnsSinceClose = json['turnsSinceClose'] as int? ?? 0;
    state._roundNumber = json['roundNumber'] as int? ?? 1;
    // A match saved before the deal was modelled carries no turn count, so
    // read it off the grids instead: more than the opening cards face up
    // anywhere means play has started.
    state._turnsPlayed =
        json['turnsPlayed'] as int? ?? (state._looksLikeADeal ? 0 : 1);
    state._startPlayerSetByHand = json['startPlayerSetByHand'] as bool? ?? false;
    return state;
  }

  /// Whether every grid is still within its opening two face-up cards.
  bool get _looksLikeADeal {
    for (var p = 0; p < playerCount; p++) {
      final faceUp = _grids[p].where((cell) => cell is! HiddenGridCell).length;
      if (faceUp > kInitialFaceUpCells) return false;
    }
    return true;
  }

  static Object? _cellToJson(GridCell cell) => switch (cell) {
    HiddenGridCell() => null,
    RevealedGridCell(:final value) => {'v': value},
    RemovedGridCell(:final value) => {'v': value, 'removed': true},
  };

  static GridCell _cellFromJson(Object? json) {
    if (json == null) return const HiddenGridCell();
    final map = (json as Map<Object?, Object?>).cast<String, Object?>();
    final value = map['v'] as int;
    return map['removed'] == true
        ? RemovedGridCell(value)
        : RevealedGridCell(value);
  }
}

/// A full copy of the mutable table state, for undo.
class _Snapshot {
  final List<List<GridCell>> grids;
  final List<int> discardPile;
  final int? drawnCard;
  final int currentPlayerIndex;
  final int? roundCloserIndex;
  final int turnsSinceClose;
  final int roundNumber;
  final int turnsPlayed;
  final bool startPlayerSetByHand;

  const _Snapshot({
    required this.grids,
    required this.discardPile,
    required this.drawnCard,
    required this.currentPlayerIndex,
    required this.roundCloserIndex,
    required this.turnsSinceClose,
    required this.roundNumber,
    required this.turnsPlayed,
    required this.startPlayerSetByHand,
  });
}
