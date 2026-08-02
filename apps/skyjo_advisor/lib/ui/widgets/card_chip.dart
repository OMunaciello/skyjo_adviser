import 'package:flutter/material.dart';

import '../card_palette.dart';

/// A single card rendered in its real Skyjo colour.
///
/// Used for the discard top and the drawn card, so those read the same way
/// as the cells in a grid.
class CardChip extends StatelessWidget {
  const CardChip({
    super.key,
    required this.value,
    this.size = 44,
    this.onTap,
    this.emptyLabel = '—',
  });

  /// The card's value, or `null` for an empty slot.
  final int? value;
  final double size;
  final VoidCallback? onTap;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    final card = value;
    final background = card == null
        ? Theme.of(context).colorScheme.surfaceContainerHighest
        : skyjoCardColor(card);
    final foreground = card == null
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : skyjoCardTextColor(card);

    return Semantics(
      label: card == null ? 'empty' : 'card $card',
      button: onTap != null,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: size,
            height: size * 1.25,
            child: Center(
              child: Text(
                card?.toString() ?? emptyLabel,
                style: TextStyle(
                  color: foreground,
                  fontSize: size * 0.42,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
