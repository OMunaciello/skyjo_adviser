# Skyjo Advisor — Project Context

## What this is

An **advisor / decision-support app for the physical card game Skyjo**, not a
digital simulation of the game. The user plays a real game with real cards
and enters what they observe (their own grid, the visible cards in other
players' grids, the discard pile top, the card they just drew) into the app.
The app tells them the optimal move. It adapts to the number of players and
to saved profiles of real, recurring opponents.

Do not build a full digital opponent / auto-play simulation. That is
explicitly out of scope for v1 — see "Non-goals" below.

## Target platforms

Android and Windows only, single Flutter codebase. Do not add iOS, web,
macOS, or Linux targets unless explicitly asked.

## Repository layout (target)

```
/packages/skyjo_engine/     pure Dart package, zero Flutter dependency
/apps/skyjo_advisor/        Flutter app (Android + Windows), depends on skyjo_engine
/tools/calibration/         standalone Dart scripts for offline heuristic tuning
```

`skyjo_engine` must never depend on Flutter. It should be usable headless
(e.g. from the calibration scripts and from tests) without pulling in any UI
code.

## Algorithm design (decided — don't relitigate without discussion)

The core insight: in Skyjo, hidden card values are **randomly dealt, not
strategically chosen** by opponents (unlike poker-style hidden information).
The deck composition is public and finite, so the probability distribution
over any hidden cell is exactly computable via Bayesian updating — no
learned opponent model is needed to handle "bluffing," because there isn't
any over card values. The only genuinely strategic hidden decision opponents
make is *when* to end the round.

This rules out a full deep-RL self-play architecture (AlphaZero-style) as
overkill. The chosen architecture instead:

1. **Belief-state tracker**: exact posterior over every hidden cell (mine and
   opponents'), computed from the reference deck composition minus every
   visible card (revealed cells across all grids, discard pile, current
   drawn card). Reference composition: 5×(-2), 10×(-1), 15×(0), 10× each of
   1–12 = 150 cards total. Make this a named, easily-editable constant —
   it should match the physical copy owned by the user; different
   printings/editions have occasionally been reported to vary slightly.

2. **Decision-time search via Monte Carlo determinization (PIMC)**: sample N
   complete hidden-card assignments consistent with the current belief, and
   for each sampled world run a full rollout to the end of the round (rounds
   are short — at most ~12 turns per player — so full rollouts are cheap,
   no need for a learned value function to cut search depth). Average the
   terminal outcomes across samples per candidate action, pick the best.

3. **Heuristic rollout policy**: a small number of named, tunable weights
   (not a neural network). Can optionally be calibrated offline via
   black-box parameter search (coordinate ascent / grid search over
   self-play batches) — see `tools/calibration/`. This is optional polish,
   not a blocking dependency for a working v1.

4. **Multiplayer aggregation**: approximate via a paranoid/max-n style
   evaluation (optimize the user's own expected score / win probability
   against opponents' modeled play) rather than solving a full multiplayer
   equilibrium.

5. **Opponent model**: starts rule-based (estimate an opponent's likely
   current score and "turns until likely round-end" from visible
   information). Designed to be pluggable so it can later be specialized
   per `PlayerProfile` using stats from logged real games against that
   person — this is the one place where learning from data has real payoff,
   conditional on having logged games. No generic ML pipeline needed.

6. **Player profiles**: stored locally, tied to real recurring opponents.
   Hold behavioral stats used by the opponent model at decision time.

## Coding conventions

- Effective Dart style. `skyjo_engine` uses `lints/recommended.yaml` (it's
  Flutter-free by design, so it can't depend on `flutter_lints`); the app
  uses `flutter_lints`.
- `skyjo_engine` should be immutable/pure-function style where practical —
  it's the part of the codebase where correctness matters most, and it
  needs to be easy to unit test and to run headless in the calibration
  harness.
- Write tests for engine logic as you go, not as an afterthought. UI code
  can be lighter on tests.
- Clear, meaningful commit messages. No need for a rigid convention, but
  don't bundle unrelated changes in one commit.

## Non-goals for v1

- No digital opponent / full game simulation mode.
- No deep learning or neural network training pipeline of any kind.
- No iOS, web, macOS, or Linux support.
- No backend / server component — everything is local to the device.
