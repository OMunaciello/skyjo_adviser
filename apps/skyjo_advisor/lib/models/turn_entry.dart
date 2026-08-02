import 'package:flutter/foundation.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

/// The three shapes a Skyjo turn can take.
///
/// Every legal turn is exactly one of these, which is what lets the app log
/// a turn in as little as two taps: once the shape and the target cell are
/// known, most of the remaining values are already implied by the table
/// state rather than needing to be typed.
enum TurnShape {
  /// Took the face-up top of the discard pile and swapped it into a cell.
  ///
  /// The incoming value is the discard top, which the app already knows.
  /// The outgoing value becomes the new discard top — also already known
  /// whenever the target cell was face-up.
  tookDiscard,

  /// Drew from the deck, kept the card, and swapped it into a cell.
  ///
  /// The incoming value has to be read off the table (it is now face-up in
  /// the grid). The outgoing value is known if the cell was face-up.
  drewAndKept,

  /// Drew from the deck, threw it away, and flipped a face-down cell.
  drewAndDiscarded,
}

extension TurnShapeLabel on TurnShape {
  /// Short label for the turn-shape buttons.
  String get shortLabel => switch (this) {
    TurnShape.tookDiscard => 'Took discard',
    TurnShape.drewAndKept => 'Drew · kept',
    TurnShape.drewAndDiscarded => 'Drew · flipped',
  };

  /// One-line explanation shown while the shape is armed.
  String get hint => switch (this) {
    TurnShape.tookDiscard => 'Tap the cell the discard went into',
    TurnShape.drewAndKept => 'Tap the cell the drawn card went into',
    TurnShape.drewAndDiscarded => 'Tap the cell they flipped face-up',
  };
}

/// Which value of a [TurnEntry] is being asked for.
enum TurnField { kept, revealed, discarded, outflow }

/// The next thing the app needs from the user to complete a turn.
sealed class TurnPrompt {
  const TurnPrompt();

  String get label;
}

/// Waiting for the user to tap a target cell.
final class CellPrompt extends TurnPrompt {
  const CellPrompt(this.label);

  @override
  final String label;
}

/// Waiting for the user to pick a card value on the pad.
final class ValuePrompt extends TurnPrompt {
  const ValuePrompt(this.label, this.field);

  @override
  final String label;

  final TurnField field;
}

/// A turn being entered, filled in one field at a time.
///
/// Immutable: each answered prompt produces a new instance, so the screen's
/// entry state is a plain value and undo/cancel need no bookkeeping.
@immutable
class TurnEntry {
  final TurnShape shape;
  final int playerIndex;
  final int? cellIndex;

  /// Card kept from the deck, for [TurnShape.drewAndKept].
  final int? keptValue;

  /// Card flipped face-up, for [TurnShape.drewAndDiscarded].
  final int? revealedValue;

  /// Card thrown away, for [TurnShape.drewAndDiscarded].
  final int? discardedValue;

  /// Card that came out of the target cell and onto the discard pile.
  ///
  /// Only ever asked for when the target cell was face-down; when it was
  /// face-up the app already knows what left it.
  final int? outflowValue;

  const TurnEntry({
    required this.shape,
    required this.playerIndex,
    this.cellIndex,
    this.keptValue,
    this.revealedValue,
    this.discardedValue,
    this.outflowValue,
  });

  TurnEntry copyWith({
    int? cellIndex,
    int? keptValue,
    int? revealedValue,
    int? discardedValue,
    int? outflowValue,
  }) => TurnEntry(
    shape: shape,
    playerIndex: playerIndex,
    cellIndex: cellIndex ?? this.cellIndex,
    keptValue: keptValue ?? this.keptValue,
    revealedValue: revealedValue ?? this.revealedValue,
    discardedValue: discardedValue ?? this.discardedValue,
    outflowValue: outflowValue ?? this.outflowValue,
  );

  /// Fills in whichever field [prompt] was asking about.
  TurnEntry withValue(TurnField field, int value) => switch (field) {
    TurnField.kept => copyWith(keptValue: value),
    TurnField.revealed => copyWith(revealedValue: value),
    TurnField.discarded => copyWith(discardedValue: value),
    TurnField.outflow => copyWith(outflowValue: value),
  };

  /// What still has to be answered before this turn can be applied, or
  /// `null` when the entry is complete.
  ///
  /// [grid] is the target player's grid *before* the turn — the state of
  /// the target cell is what decides whether the outgoing card has to be
  /// asked for at all.
  TurnPrompt? nextPrompt(PlayerGrid grid) {
    final index = cellIndex;
    if (index == null) return CellPrompt(shape.hint);

    final before = grid.cells[index];
    final needsOutflow = before is HiddenGridCell;

    switch (shape) {
      case TurnShape.tookDiscard:
        if (needsOutflow && outflowValue == null) {
          return const ValuePrompt(
            'Card that came out of the cell (now on the discard)',
            TurnField.outflow,
          );
        }
      case TurnShape.drewAndKept:
        if (keptValue == null) {
          return const ValuePrompt(
            'Card they kept — now face-up in that cell',
            TurnField.kept,
          );
        }
        if (needsOutflow && outflowValue == null) {
          return const ValuePrompt(
            'Card that came out of the cell (now on the discard)',
            TurnField.outflow,
          );
        }
      case TurnShape.drewAndDiscarded:
        if (revealedValue == null) {
          return const ValuePrompt(
            'Card they flipped face-up',
            TurnField.revealed,
          );
        }
        if (discardedValue == null) {
          return const ValuePrompt(
            'Card they drew and threw away',
            TurnField.discarded,
          );
        }
    }
    return null;
  }

  /// Whether [cellIndex] is a legal target for this shape.
  ///
  /// Removed cells are gone from the grid entirely, and you can only flip a
  /// card that is still face-down.
  bool isLegalTarget(PlayerGrid grid, int index) {
    final cell = grid.cells[index];
    if (cell is RemovedGridCell) return false;
    if (shape == TurnShape.drewAndDiscarded) return cell is HiddenGridCell;
    return true;
  }
}
