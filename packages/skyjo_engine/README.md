# skyjo_engine

The brain behind [Skyjo Advisor](../../README.md): belief tracking and
decision search for the card game Skyjo.

Pure Dart, **zero Flutter dependency** — it has to stay runnable headless from
unit tests and from the offline calibration harness in
[`tools/calibration`](../../tools/calibration). Never add an import of
`package:flutter/...` to this package.

Not published to pub.dev; consumed by path from the app.

## What it does

Given only what is publicly visible at a real table, rank every legal move for
the player to act.

- **Exact belief state.** The deck composition is public and finite, and
  hidden values are dealt at random rather than chosen, so the posterior over
  any face-down cell is exactly the reference deck minus everything visible.
  No estimation, no learned model.
- **Monte Carlo determinization (PIMC).** Sample complete hidden-card
  assignments consistent with that belief, play every candidate move out to
  the end of the round in each sampled world, average the terminal scores.
  All actions share the same sampled worlds and the same policy random stream,
  so the comparison is paired and small differences survive the noise.
- **Heuristic rollout policy.** Six named, documented weights — not a neural
  network — tunable offline against self-play batches.

The full rationale is in [CLAUDE.md](../../CLAUDE.md#algorithm-design-decided--dont-relitigate-without-discussion).

## Usage

```dart
import 'package:skyjo_engine/skyjo_engine.dart';

void main() {
  // Your grid: mostly face-down, with a 9 and a -1 already flipped.
  final myCells = List<GridCell>.filled(kGridSize, const HiddenGridCell());
  myCells[0] = const RevealedGridCell(9);
  myCells[5] = const RevealedGridCell(-1);

  final state = PublicGameState(
    grids: [
      PlayerGrid(cells: myCells),
      PlayerGrid.allHidden(),
    ],
    discardPile: [4],   // last entry is the top of the pile
    currentPlayerIndex: 0,
  );

  final decision = DecisionEngine(samples: 300).decide(state);

  print(decision.bestAction);           // e.g. TakeDiscardAndSwap(0)
  for (final evaluation in decision.evaluations) {
    print(evaluation);                  // ranked, best first
  }
}
```

`decide` ranks by expected *(own score − best opponent score)*, so it will
prefer a marginally worse absolute score when that hurts the leader more.
`ActionEvaluation.expectedOwnScore` is reported alongside it.

## Key types

| Type | Role |
| --- | --- |
| [`PublicGameState`](lib/src/game_state.dart) | Everything visible at the table: grids, discard pile, drawn card, whose turn, who closed the round. Holds no hidden information. |
| [`GridCell`](lib/src/game_state.dart) | Sealed: `HiddenGridCell`, `RevealedGridCell`, `RemovedGridCell` (cleared by the three-in-a-column rule). |
| [`BeliefState`](lib/src/belief.dart) | The exact posterior over hidden cards, derived from a `PublicGameState`. |
| [`AdvisorAction`](lib/src/action.dart) | Sealed: `DrawFromDeck`, `TakeDiscardAndSwap`, `SwapDrawnCard`, `DiscardDrawnAndReveal`. |
| [`DecisionEngine`](lib/src/decision_engine.dart) | The PIMC search. `decide` returns a ranked `Decision`. |
| [`PolicyWeights`](lib/src/policy_weights.dart) | The rollout policy's tunable knobs. |
| [`OpponentEstimate`](lib/src/opponent_model.dart) | Rule-based read on an opponent's likely score and turns-to-close. |
| [`PlayerProfile`](lib/src/player_profile.dart) | Per-opponent behavioural stats the opponent model can specialise on, plus that opponent's own fitted `PolicyWeights`. |
| [`RoundSimulation`](lib/src/round_simulation.dart) / [`SelfPlay`](lib/src/self_play.dart) | Determinized rollouts and headless self-play, used by search and calibration. |
| [`ObservedDecision`](lib/src/observed_decision.dart) | One logged decision: the position, and what the player actually did. |
| [`PolicyWeightsFitter`](lib/src/weight_fitting.dart) | Estimates one player's weights from their decision log. |
| [`PopulationPolicyWeights`](lib/src/population_weights.dart) | The average across profiles, and the shrinkage blend toward it. |
| [`CoordinateSearch`](lib/src/weight_search.dart) | Derivative-free weight search, shared by fitting and offline calibration. |

## Per-opponent weights (groundwork, not yet wired in)

The search still rolls every opponent out with one shared policy. The
estimation machinery for specialising that per person exists and is tested,
waiting on real decision logging in the app:

```dart
// A log of what one opponent actually did, position by position.
final fit = const PolicyWeightsFitter().fit(
  log: decisions,
  // Fit only what a log can pin down — see the class docs on
  // identifiability before widening this.
  parameters: const ['hiddenCellWeight', 'swapGainThreshold'],
);

final profile = existing.copyWith(
  gamesLogged: existing.gamesLogged + gamesJustLogged,
  estimatedWeights: fit.weights,
);

// Shrink that fit toward everybody's average, by how much evidence it has.
final pooled = PopulationPolicyWeights.fromProfiles(allProfiles);
final useThese = pooled.blendedFor(profile);
```

A fit from three games is mostly noise, which is what the blend is for:
`kPopulationPriorStrength` games' worth of population average is mixed in,
so a thinly-logged profile behaves like a typical player and a heavily
logged one behaves like themselves. Self-play doubles as a synthetic log
generator (`SelfPlay.playRound`'s `onDecision`), which is how the fit is
tested against a known answer.

## Gotchas

- **`decide` needs full 12-cell grids** for every player — column elimination
  depends on the 3×4 shape. It throws an `ArgumentError` otherwise.
- **List cards removed by the three-in-a-column rule in `discardPile`**, and
  mark the cells `RemovedGridCell`. That is physically where those cards go,
  it keeps `discardPileTop` correct, and it subtracts them from the belief
  pool exactly once. `BeliefState` deliberately does not count
  `RemovedGridCell` values a second time.
- **Set `roundCloserIndex` explicitly** once someone closes. It can't be
  inferred once the final lap is under way, and only the closer risks the
  doubling penalty, so guessing wrong changes the scores materially.
- **`BeliefState` throws a `StateError`** if the entered state contains more
  copies of a value than the deck holds — that's a data-entry mistake
  surfacing, not an engine bug.
- **Deck composition lives in one constant.** If your physical copy differs,
  edit [`kReferenceDeckComposition`](lib/src/deck.dart); nothing else
  hard-codes deck contents.

## Development

```sh
dart pub get
dart analyze
dart test
```

Search results are stochastic — pass a seeded `Random` to `DecisionEngine`
when you need a reproducible result, and assert on properties rather than
exact floats. See [CONTRIBUTING.md](../../CONTRIBUTING.md).
