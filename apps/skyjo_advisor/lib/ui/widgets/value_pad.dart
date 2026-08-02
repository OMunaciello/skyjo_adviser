import 'package:flutter/material.dart';

import '../card_palette.dart';

/// An extra, non-numeric button on the value pad.
class PadAction {
  const PadAction({required this.label, required this.onPressed, this.icon});

  final String label;
  final IconData? icon;
  final VoidCallback onPressed;
}

/// The card-value keypad: every value in the deck, in its real colour.
///
/// Occupies the same bottom zone as the advice panel and appears only while
/// a value is actually being asked for, which keeps the grids on screen the
/// rest of the time.
class ValuePad extends StatelessWidget {
  const ValuePad({
    super.key,
    required this.prompt,
    required this.onValue,
    this.actions = const [],
    this.onCancel,
  });

  /// What the value being asked for means, e.g. "Card they flipped".
  final String prompt;

  final ValueChanged<int> onValue;

  /// Extra buttons shown under the values, e.g. "face-down" when editing a
  /// cell directly.
  final List<PadAction> actions;

  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        // Five across on a phone gives comfortable 60-70px targets; wider
        // screens fit the whole deck on one row.
        final columns = constraints.maxWidth >= 640 ? kCardValues.length : 5;

        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      prompt,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (onCancel != null)
                    TextButton.icon(
                      onPressed: onCancel,
                      icon: const Icon(Icons.close, size: 18),
                      label: const Text('Cancel'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: columns,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                childAspectRatio: 1.35,
                children: [
                  for (final value in kCardValues)
                    _ValueButton(value: value, onPressed: () => onValue(value)),
                ],
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final action in actions)
                      OutlinedButton.icon(
                        onPressed: action.onPressed,
                        icon: Icon(action.icon ?? Icons.edit, size: 18),
                        label: Text(action.label),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ValueButton extends StatelessWidget {
  const _ValueButton({required this.value, required this.onPressed});

  final int value;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: skyjoCardColor(value),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Center(
          child: Text(
            '$value',
            style: TextStyle(
              color: skyjoCardTextColor(value),
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
