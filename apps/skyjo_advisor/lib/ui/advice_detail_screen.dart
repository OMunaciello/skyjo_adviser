import 'package:flutter/material.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

import 'action_text.dart';

/// The "why?" view: every candidate move the engine considered, ranked.
///
/// Pushed rather than inline, because at the table only the top line
/// matters — this is for after the game, or when a recommendation looks
/// surprising and you want to see how close the runner-up was.
class AdviceDetailScreen extends StatelessWidget {
  const AdviceDetailScreen({
    super.key,
    required this.decision,
    required this.discardTop,
    required this.drawnCard,
  });

  final Decision decision;
  final int? discardTop;
  final int? drawnCard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final evaluations = decision.evaluations;
    final best = evaluations.first.expectedScoreDifferential;
    final worst = evaluations.last.expectedScoreDifferential;
    final spread = (worst - best).abs();

    return Scaffold(
      appBar: AppBar(title: const Text('All candidate moves')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Text(
              'Ranked by expected score against the best opponent — lower is '
              'better, negative means winning the round on average. Every '
              'move was played out over the same '
              '${evaluations.first.samples} sampled worlds, so the '
              'comparison between them is paired.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.separated(
              itemCount: evaluations.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final evaluation = evaluations[index];
                final lossVsBest = evaluation.expectedScoreDifferential - best;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: index == 0
                        ? theme.colorScheme.primary
                        : theme.colorScheme.surfaceContainerHighest,
                    foregroundColor: index == 0
                        ? theme.colorScheme.onPrimary
                        : theme.colorScheme.onSurfaceVariant,
                    child: Text('${index + 1}'),
                  ),
                  title: Text(
                    describeAction(
                      evaluation.action,
                      discardTop: discardTop,
                      drawnCard: drawnCard,
                    ),
                    style: TextStyle(
                      fontWeight: index == 0
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: spread == 0 ? 0 : 1 - (lossVsBest / spread),
                        minHeight: 4,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'vs. best opponent '
                        '${_signed(evaluation.expectedScoreDifferential)}'
                        '  ·  own ${evaluation.expectedOwnScore
                            .toStringAsFixed(1)}'
                        '${index == 0 ? '' : '  ·  '
                            '${_signed(lossVsBest)} vs. top move'}',
                      ),
                    ],
                  ),
                  isThreeLine: true,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

String _signed(double value) =>
    '${value >= 0 ? '+' : ''}${value.toStringAsFixed(2)}';
