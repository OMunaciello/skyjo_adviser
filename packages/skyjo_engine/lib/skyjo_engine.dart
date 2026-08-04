/// Pure Dart engine for the Skyjo advisor.
///
/// Holds the deck model, belief-state tracking and decision search. This
/// library must never import `package:flutter/...` — it has to stay runnable
/// headless from tests and from `tools/calibration`.
library;

export 'src/action.dart';
export 'src/belief.dart';
export 'src/card_multiset.dart';
export 'src/deck.dart';
export 'src/decision_engine.dart';
export 'src/determinization.dart';
export 'src/game_state.dart';
export 'src/observed_decision.dart';
export 'src/opening_flip.dart';
export 'src/opponent_model.dart';
export 'src/player_profile.dart';
export 'src/policy_weights.dart';
export 'src/population_weights.dart';
export 'src/rollout_policy.dart';
export 'src/round_simulation.dart';
export 'src/score_distribution.dart';
export 'src/self_play.dart';
export 'src/weight_fitting.dart';
export 'src/weight_search.dart';
