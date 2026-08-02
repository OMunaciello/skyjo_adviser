/// Pure Dart engine for the Skyjo advisor.
///
/// Holds the deck model, belief-state tracking and decision search. This
/// library must never import `package:flutter/...` — it has to stay runnable
/// headless from tests and from `tools/calibration`.
library;

export 'src/deck.dart';
