import 'package:flutter/material.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

/// Every distinct card value in the deck, low to high.
///
/// Derived from [kReferenceDeckComposition] rather than hard-coded, so
/// editing the engine's deck constant to match a different printing also
/// reshapes the value pad — there is no second list of card values to keep
/// in sync.
final List<int> kCardValues = kReferenceDeckComposition.keys.toList()..sort();

/// The colour of the physical Skyjo card carrying [value].
///
/// Matching the real cards is what makes entry fast: at the table you match
/// a colour you are already looking at instead of reading a number, and a
/// grid of colours can be checked at a glance.
Color skyjoCardColor(int value) {
  if (value < 0) return const Color(0xFF1D4E9C); // dark blue: -2, -1
  if (value == 0) return const Color(0xFF63BCE5); // light blue: 0
  if (value <= 4) return const Color(0xFF4E9E4A); // green: 1-4
  if (value <= 8) return const Color(0xFFE3B23C); // yellow: 5-8
  return const Color(0xFFCE4A3E); // red: 9-12
}

/// Foreground colour with enough contrast against [skyjoCardColor].
Color skyjoCardTextColor(int value) =>
    (value == 0 || (value >= 5 && value <= 8)) ? Colors.black87 : Colors.white;

/// Colour used for a face-down cell.
const Color kHiddenCellColor = Color(0xFF4A4A52);

/// Human-readable name of a cell index, e.g. `R2C3` for index 6.
String cellLabel(int index) =>
    'R${index ~/ kGridColumns + 1}C${index % kGridColumns + 1}';
