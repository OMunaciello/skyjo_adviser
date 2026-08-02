import 'package:flutter/material.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

import '../../models/match_state.dart';
import 'player_grid_view.dart';

/// The opponents, as a horizontally scrollable row of compact grids.
///
/// Scales from 2 to 8 players without changing layout, and keeps the user's
/// own grid at full size above it. Each card carries the rule-based
/// estimate of that opponent's likely score and how close they are to
/// ending the round.
class OpponentStrip extends StatelessWidget {
  const OpponentStrip({
    super.key,
    required this.match,
    required this.estimates,
    this.isCellEnabled,
    this.onTapCell,
    this.onLongPressCell,
    this.cellExtent = 30,
  });

  final MatchState match;

  /// Rule-based estimates by seat index. Missing entries just render
  /// without the summary line.
  final Map<int, OpponentEstimate> estimates;

  final bool Function(int playerIndex, int cellIndex)? isCellEnabled;
  final void Function(int playerIndex, int cellIndex)? onTapCell;
  final void Function(int playerIndex, int cellIndex)? onLongPressCell;
  final double cellExtent;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var p = 0; p < match.playerCount; p++)
            if (p != MatchState.myIndex)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _OpponentCard(
                  name: match.seats[p].name,
                  grid: match.gridOf(p),
                  estimate: estimates[p],
                  isCurrent: match.currentPlayerIndex == p,
                  isCloser: match.roundCloserIndex == p,
                  cellExtent: cellExtent,
                  isCellEnabled: isCellEnabled == null
                      ? null
                      : (cell) => isCellEnabled!(p, cell),
                  onTapCell: onTapCell == null
                      ? null
                      : (cell) => onTapCell!(p, cell),
                  onLongPressCell: onLongPressCell == null
                      ? null
                      : (cell) => onLongPressCell!(p, cell),
                ),
              ),
        ],
      ),
    );
  }
}

class _OpponentCard extends StatelessWidget {
  const _OpponentCard({
    required this.name,
    required this.grid,
    required this.estimate,
    required this.isCurrent,
    required this.isCloser,
    required this.cellExtent,
    this.isCellEnabled,
    this.onTapCell,
    this.onLongPressCell,
  });

  final String name;
  final PlayerGrid grid;
  final OpponentEstimate? estimate;
  final bool isCurrent;
  final bool isCloser;
  final double cellExtent;
  final bool Function(int index)? isCellEnabled;
  final void Function(int index)? onTapCell;
  final void Function(int index)? onLongPressCell;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = estimate;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: isCurrent
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
            : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border.all(
          color: isCurrent
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: isCurrent ? 1.6 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isCloser) ...[
                Icon(Icons.flag, size: 12, color: theme.colorScheme.error),
                const SizedBox(width: 3),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          Text(
            summary == null
                ? ' '
                : '~${summary.scoreDistribution.mean.round()} pts · '
                      '${summary.turnsUntilLikelyClose.toStringAsFixed(1)}t',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          PlayerGridView(
            grid: grid,
            cellExtent: cellExtent,
            isCellEnabled: isCellEnabled,
            onTapCell: onTapCell,
            onLongPressCell: onLongPressCell,
          ),
        ],
      ),
    );
  }
}
