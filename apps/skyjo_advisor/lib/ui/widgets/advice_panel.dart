import 'package:flutter/material.dart';

import '../../models/match_state.dart';
import '../../services/decision_service.dart';
import '../action_text.dart';

/// The advice face of the bottom zone: what the engine recommends right
/// now, refreshed on every edit.
///
/// Kept on the game screen rather than behind navigation, because at a real
/// table a screen transition per turn is exactly the friction this app
/// exists to remove.
class AdvicePanel extends StatelessWidget {
  const AdvicePanel({
    super.key,
    required this.match,
    required this.service,
    required this.onOpenDetail,
  });

  final MatchState match;
  final DecisionService service;
  final VoidCallback onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
      child: Row(
        children: [
          Expanded(child: _buildBody(context, theme)),
          if (service.decision != null)
            IconButton(
              onPressed: onOpenDetail,
              icon: const Icon(Icons.chevron_right),
              tooltip: 'All candidate moves',
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, ThemeData theme) {
    final inconsistency = match.consistencyError;
    if (inconsistency != null) {
      return _message(
        theme,
        title: 'Entered cards don\'t match the deck',
        detail: inconsistency,
        tone: theme.colorScheme.error,
        icon: Icons.error_outline,
      );
    }

    if (match.awaitingMyOpeningFlips) {
      return _buildOpeningAdvice(theme);
    }

    if (match.isRoundOver) {
      return _message(
        theme,
        title: 'Round over',
        detail: 'Score it, then start the next round from the menu.',
        icon: Icons.flag_outlined,
      );
    }

    if (!match.isMyTurn) {
      final name = match.seats[match.currentPlayerIndex].name;
      return _message(
        theme,
        title: '$name\'s turn',
        detail: 'Log what they did with the buttons below.',
        icon: Icons.hourglass_empty,
      );
    }

    final error = service.error;
    if (error != null) {
      return _message(
        theme,
        title: 'Could not work out a move',
        detail: error,
        tone: theme.colorScheme.error,
        icon: Icons.error_outline,
      );
    }

    final decision = service.decision;
    if (decision == null) return _thinking(theme);

    final best = decision.best;
    return _advice(
      theme,
      headline: describeAction(
        best.action,
        discardTop: match.discardTop,
        drawnCard: match.drawnCard,
      ),
      detail:
          'vs. best opponent '
          '${_signed(best.expectedScoreDifferential)}  ·  '
          'own ${best.expectedOwnScore.toStringAsFixed(1)}  ·  '
          'n=${best.samples}',
    );
  }

  /// The deal face: which cards to turn over, before anyone has moved.
  ///
  /// Reports how close the candidates were, which for this decision is not a
  /// footnote. Every face-down cell holds the same distribution, so the only
  /// thing separating two openings is which columns they land in — an effect
  /// small enough that the search usually cannot resolve it, and saying so
  /// is more useful than dressing a coin flip up as a recommendation.
  Widget _buildOpeningAdvice(ThemeData theme) {
    final error = service.error;
    if (error != null) {
      return _message(
        theme,
        title: 'Could not work out a flip',
        detail: error,
        tone: theme.colorScheme.error,
        icon: Icons.error_outline,
      );
    }

    final advice = service.openingFlip;
    if (advice == null) return _thinking(theme);

    final best = advice.best;
    final startPercent = (best.startProbability * 100).round();
    return _advice(
      theme,
      headline: describeOpeningFlip(best.flip),
      detail: [
        openingFlipRationale(best.flip, match.gridOf(MatchState.myIndex)),
        'you start $startPercent%',
        if (advice.isConclusive)
          'ahead by ${advice.margin!.toStringAsFixed(1)}'
        else
          'the alternatives are within noise',
        'n=${best.samples}',
      ].join('  ·  '),
    );
  }

  Widget _thinking(ThemeData theme) => Row(
    children: [
      const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      const SizedBox(width: 12),
      Text('Thinking…', style: theme.textTheme.titleMedium),
    ],
  );

  /// The recommendation itself: a headline to act on, and the numbers
  /// behind it. Dimmed while the search is catching up with the table.
  Widget _advice(
    ThemeData theme, {
    required String headline,
    required String detail,
  }) {
    return Opacity(
      opacity: service.isStale || service.isBusy ? 0.55 : 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'ADVICE',
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.2,
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (service.isBusy) ...[
                const SizedBox(width: 8),
                const SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                ),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Text(
            headline,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            detail,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _message(
    ThemeData theme, {
    required String title,
    required String detail,
    required IconData icon,
    Color? tone,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: tone ?? theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: tone,
                ),
              ),
              Text(
                detail,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Formats a score differential with an explicit sign — the sign is the
/// point of the number, so it should never be implicit.
String _signed(double value) =>
    '${value >= 0 ? '+' : ''}${value.toStringAsFixed(1)}';
