import 'package:skyjo_engine/skyjo_engine.dart';

/// Placeholder entry point for the offline heuristic-tuning harness.
///
/// Real calibration (coordinate ascent / grid search over the rollout policy
/// weights) lands here once the engine exposes a tunable policy. For now this
/// only proves the headless engine dependency resolves and runs without
/// Flutter.
void main(List<String> arguments) {
  print('skyjo_engine reference deck: $referenceDeckSize cards');
}
