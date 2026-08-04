# Skyjo Advisor

[![CI](https://github.com/OMunaciello/skyjo_adviser/actions/workflows/ci.yml/badge.svg)](https://github.com/OMunaciello/skyjo_adviser/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](./LICENSE)

A decision-support app for the **physical** card game
[Skyjo](https://fr.wikipedia.org/wiki/Skyjo). You play with real cards at a
real table; you type in what you can see — your grid, the cards face-up in
other players' grids, the discard pile, the card you just drew — and the app
tells you the best move and why.

**This is an advisor, not a Skyjo game.** There is no digital opponent, no
auto-play, no way to play a round against the computer. Every card the app
knows about is a card you told it about. If you're looking for a playable
Skyjo implementation, this isn't one.

## Download

No install toolchain needed — grab a binary:

| Platform | Download | Then |
| --- | --- | --- |
| **Android** | [skyjo-advisor-android.apk](https://github.com/OMunaciello/skyjo_adviser/releases/latest/download/skyjo-advisor-android.apk) | Open the file. Android will ask you to allow installing from this source. |
| **Windows** | [skyjo-advisor-windows-x64.zip](https://github.com/OMunaciello/skyjo_adviser/releases/latest/download/skyjo-advisor-windows-x64.zip) | Unzip anywhere, run `skyjo_advisor.exe`. |

Both links always serve the newest version. Older builds are on the
[releases page](https://github.com/OMunaciello/skyjo_adviser/releases).

*(The links go live with the first tagged release — until then, build from
source as described below.)*

Two things to expect:

- **Windows: keep the folder together.** `skyjo_advisor.exe` will not start on
  its own — it needs the `.dll` files and the `data/` directory that ship
  beside it in the zip. SmartScreen will also warn about an unknown publisher,
  since the build is unsigned.
- **The APK is signed with a debug keystore**, not a release key. It installs
  and runs fine, but a future properly-signed build won't upgrade over it —
  you'd have to uninstall first.

### Where the binaries come from

Pushing a tag builds both targets and publishes them:

```sh
git tag v0.1.0 && git push origin v0.1.0
```

See [.github/workflows/release.yml](.github/workflows/release.yml). After a
local release build instead, the same binaries are at:

| Platform | Path after a local build |
| --- | --- |
| **Android** | `apps/skyjo_advisor/build/app/outputs/flutter-apk/app-release.apk` |
| **Windows** | `apps/skyjo_advisor/build/windows/x64/runner/Release/skyjo_advisor.exe` |

See [Building](#building) for the commands. Every green CI run on any branch
also attaches both as workflow artifacts, which is handy for testing an
unreleased change — those expire after 90 days.

The platform projects themselves — Gradle config, manifests, the Windows
runner — live in [apps/skyjo_advisor/android/](apps/skyjo_advisor/android/) and
[apps/skyjo_advisor/windows/](apps/skyjo_advisor/windows/). Everything under
`build/` is generated output and is git-ignored.

## Screenshots

<!-- Drop images into docs/screenshots/ and swap the placeholders below for
     the real thing. See docs/screenshots/README.md for what to capture. -->

| Setup | At the table | Why this move |
| --- | --- | --- |
| _screenshot pending_ | _screenshot pending_ | _screenshot pending_ |
| Seat count, seating order, opponent profiles | Your grid, opponents' visible cards, the recommendation | Every candidate move ranked, with expected scores |

## How you use it

1. **Setup** — pick how many players are at the table and who is sitting
   where. Recurring opponents can be attached to a saved profile.
2. **Deal** — the panel first tells you *which* two of your own cards to turn
   over, then you tap in what they turned out to be, along with the two each
   opponent flipped. The highest face-up total takes the first turn, and the
   app works out who that is as soon as the last card is entered.
3. **Your turn** — the advice panel names the move: draw from the deck, take
   the discard into a specific cell, swap your drawn card, or throw it away
   and flip. Tap through to see every candidate ranked.
4. **Their turns** — enter what each opponent reveals or discards. That
   information sharpens the advice for your next turn: every card that
   becomes visible is one fewer unknown in the deck.
5. **Round end** — record who closed the round; the app scores it and rolls
   into the next one. A match in progress survives closing the app.

## Layout

| Path | What it is |
| --- | --- |
| [packages/skyjo_engine/](packages/skyjo_engine/) | Pure Dart engine — deck model, belief tracking, decision search. No Flutter dependency. |
| [apps/skyjo_advisor/](apps/skyjo_advisor/) | Flutter app (Android + Windows), depends on the engine by path. |
| [tools/calibration/](tools/calibration/) | Headless Dart scripts for offline heuristic tuning and benchmarking. |

The engine is deliberately Flutter-free so it stays unit-testable and can run
headless from the calibration harness. See [CLAUDE.md](CLAUDE.md) for the full
design rationale and the decisions behind it.

## How the engine works

Skyjo has hidden information, but — unlike poker — none of it is *chosen*.
Hidden card values are dealt at random, so opponents cannot bluff about what
their face-down cards are worth. The only genuinely strategic hidden decision
anyone makes is *when* to end the round.

That single observation is what keeps this tractable without any machine
learning: if nobody can lie to you about values, you don't need to model a
liar. You need arithmetic. The deck is public and finite, so the probability
of every unseen card is not estimated — it is *computed*.

### The pipeline

Every edit you make at the table re-runs this end to end, in a background
isolate, and re-ranks the moves:

```mermaid
flowchart TD
    A["PublicGameState<br/><i>only what's visible at the table</i>"] --> B["BeliefState<br/><i>150-card deck − everything seen</i>"]
    B --> C["Determinize<br/><i>deal the unseen pool into every face-down<br/>cell, leftovers become the draw pile</i>"]
    C --> D["Rollout<br/><i>play each candidate move to the<br/>end of the round in that world</i>"]
    D -->|"× N sampled worlds"| C
    D --> E["Average terminal scores<br/><i>per candidate action</i>"]
    E --> F["Decision<br/><i>actions ranked by score differential</i>"]
```

The sections below walk through that pipeline in order.

### 1. Input: only what a player can see

The engine's entire input is a
[`PublicGameState`](packages/skyjo_engine/lib/src/game_state.dart) — every
grid as observed at the table, the full discard pile *history*, the card you
just drew, whose turn it is, and who (if anyone) has closed the round. It
holds no hidden information of its own. Cells are a sealed type: `Hidden`,
`Revealed`, or `Removed` by the three-in-a-column rule.

Two entry details are load-bearing rather than cosmetic. The discard pile is
kept as full history, not just its top card, because every card ever discarded
stays publicly known and must stay subtracted from the pool. And cards cleared
by a completed column are listed in that pile too — that is physically where
they go, and it makes them subtract exactly once instead of twice.

### 2. Belief state: an exact posterior, not an estimate

A Skyjo deck has a fixed, public composition: 5×(−2), 10×(−1), 15×(0), and
10 copies each of 1–12 — 150 cards. Everything visible at the table (face-up
cells in every grid, the whole discard pile, the card in your hand) is
subtracted from that multiset. What's left is the pool of unknown cards.

Here is the part that does the real work. Conditional on what's visible, the
assignment of remaining values to remaining hidden positions is a **uniformly
random permutation**. So the marginal distribution over *any* single face-down
cell — yours, an opponent's, or the next card off the draw pile — is exactly
the normalised remaining pool, and it is the *same* distribution for all of
them. There is nothing to condition on per cell, because nothing distinguishes
one face-down position from another.

Concretely: if 40 cards are visible and none of them is a −2, then all five
−2s are still out there among the 110 unknowns, and every single face-down
cell has a 5/110 ≈ 4.5% chance of being one. Flip a card, and every remaining
cell's distribution shifts — which is why entering what opponents reveal
sharpens your own advice.

This is exact. No approximation, no sampling, no learned model. See
[belief.dart](packages/skyjo_engine/lib/src/belief.dart). If you enter more
copies of a value than the deck holds, it throws rather than quietly
renormalising — that's a data-entry slip surfacing, and silently wrong advice
is worse than none.

The reference composition lives in one editable constant,
[`kReferenceDeckComposition`](packages/skyjo_engine/lib/src/deck.dart) — some
printings have been reported to differ, and nothing else in the engine
hard-codes deck contents.

### 3. Search: Monte Carlo determinization (PIMC)

Knowing the distribution isn't the same as knowing the move: a 4.5% chance of
a −2 doesn't tell you whether to swap. To rank moves, the engine runs
**Perfect Information Monte Carlo** — turn a hard hidden-information problem
into many easy perfect-information ones:

1. **Determinize.** Shuffle the unknown pool and deal it out: one card to each
   face-down cell across every grid, and whatever is left over becomes the
   draw pile, in order. That's a complete "world" consistent with everything
   you've observed — one specific way reality could be.
2. **Roll out.** In that world, where every card is known, play *each*
   candidate move out to the end of the round and record the final scores.
3. **Repeat and average.** Do it across a few hundred worlds. A move's value
   is its mean outcome over all of them.

Rounds are short — at most ~12 turns per player — so a rollout runs to the
actual end of the round. There is no need for a learned value function to cut
the search off early, which is precisely the dependency that would have
dragged a neural network into this project.

Two details do a lot of the work here:

- **Paired sampling (common random numbers).** Every candidate action is
  evaluated against the *same* sampled worlds *and* the same policy random
  stream — each world draws one seed, reused for every action. The comparison
  between two similar moves is therefore paired, so the shared luck of the
  deal cancels out instead of drowning a real 0.4-point difference in the
  noise of a lucky shuffle.
- **Ranking by differential, not raw score.** Actions are ordered by expected
  *(own score − best opponent score)*, not by own score alone. A marginally
  worse absolute result still wins if it hurts the leader more —
  `expectedOwnScore` is reported alongside, so you can see the trade.

See [decision_engine.dart](packages/skyjo_engine/lib/src/decision_engine.dart).

### 4. What a rollout actually scores

A rollout isn't a heuristic evaluation — it plays the real rules to the end of
the round, so the ranking accounts for:

- **Three-in-a-column.** Three equal face-up cards in a column are removed and
  score nothing. Worth chasing for a column of 12s; actively harmful for a
  column of −2s, and the policy scores that correctly signed.
- **Who closes, and the final lap.** The round ends when someone resolves
  their whole grid; everyone else gets one more turn. A player already
  resolved takes no further turns.
- **The doubling penalty.** A closer whose score is positive and who fails to
  finish *strictly* lowest has it **doubled**. This is the reason closing
  early is a gamble rather than free tempo, and it's why the app asks you to
  record who closed instead of guessing — during the final lap two grids can
  both be fully resolved, only one of them took the penalty, and getting it
  backwards changes the score materially.

See [round_simulation.dart](packages/skyjo_engine/lib/src/round_simulation.dart).

### 5. Rollout policy: a handful of named weights

Inside a rollout, all players act under a heuristic policy driven by six
tunable, documented weights — how much a face-down cell is worth, how much a
completed column is worth, when to take the discard, and so on. Not a neural
network; just numbers a black-box parameter search can perturb. See
[policy_weights.dart](packages/skyjo_engine/lib/src/policy_weights.dart).

The defaults are risk-neutral (every effect scored at face value) except
`hiddenCellWeight`, which is 0.65. You can re-run the comparison yourself:

```sh
cd tools/calibration
dart pub get
dart run bin/compare_policies.dart --round-robin --games=400
```

#### How the weights were chosen

Nothing here is learned. Every weight was picked by **black-box comparison
over self-play batches** — propose a configuration, play it against a
reference, keep what measurably wins. The full record:

**`hiddenCellWeight = 0.65` is the only tuned weight.** Self-play puts the
optimum on a broad plateau between roughly 0.50 and 0.75. At 0.65 it beats
risk-neutral play (1.0) **77.3% to 22.7%**, and falls off sharply above 0.85
and below 0.25. The intuition: swapping into a face-down cell throws away a
card you haven't seen, so the option value of leaving it face-down exceeds its
raw expectation. Every other weight sits at its neutral value because no
tested alternative beat it.

**A wider sweep in August 2026 tried to improve on that and failed to.** It
searched `hiddenCellWeight` × `swapGainThreshold` — coarse grid, then fine,
then along the ridge — as a gauntlet against two fixed references (`baseline`
and `column-blind`) rather than a full round-robin, at 4,000–8,000 games per
matchup across several seeds, with antithetic seating pairs so deal luck and
turn-order cancel. Findings:

- Candidates did beat baseline in rollout self-play: `swapGainThreshold ≈ 1.5`
  with `hiddenCellWeight 0.75` won by **+2.2pp at 3 players and +3.3pp at 4**,
  replicated on independent seeds.
- **Run through the actual PIMC search, none of them confirmed** — the
  strongest rollout candidate was the one the real search liked *least*.
  The defaults were therefore left alone.
- **Do not lower `hiddenCellWeight` below 0.65.** It helps slightly heads-up
  but *reverses sign* at 3–4 players (−3.0pp, −4.4pp), and the app is used
  multiplayer.
- `swapGainThreshold` is the more promising axis if anyone revisits this, but
  note it currently gates two different behaviours at once (whether to take
  the discard, and whether to swap or flip), so a gain can't be attributed to
  either.

**The trap worth knowing before you tune anything.** In `compare_policies.dart`
the weights *are* the player. In the app they are the *evaluator inside
rollouts*, and a stronger player is not automatically a better evaluator —
a well-known effect in PIMC and MCTS search. Treat rollout-only self-play
results as suggestive of search behaviour, never as confirmation of it.
Confirm candidates by driving `DecisionEngine` itself before believing them.

Two more measurement hazards, both of which have already produced misleading
numbers here:

- **Selection bias.** The winner of a wide sweep is biased upward simply by
  being the maximum of many noisy estimates. In the sweep above, the coarse
  winner regressed from 51.9% to 50.8% on a fresh seed. Always re-run
  finalists on seeds they weren't selected on.
- **Points per round can hide a real effect.** One candidate improved win rate
  by ~1.9pp while mean points per round moved 19.90 → 19.89. A harness
  measuring only points per round would have scored that as nothing.

### 6. Opponents and profiles

Multiplayer is approximated max-n style — optimise your own outcome against
modelled opponents rather than solving a full multiplayer equilibrium, which
would cost far more than it's worth for a phone at a kitchen table. Inside a
rollout, opponents play the same heuristic policy you do.

Alongside the search, a rule-based model reads each opponent from visible
information alone: the exact distribution over their current grid total
(known face-up cells, plus the shared posterior over their hidden ones) and
how many turns they plausibly need before they *can* close. That's the
"when does someone end this round" signal that the card probabilities can't
give you.

It's deliberately pluggable. Saved
[`PlayerProfile`](packages/skyjo_engine/lib/src/player_profile.dart) stats —
pace, closing-risk bias — can specialise it per real, recurring opponent, which
is the one place in this design where learning from logged games would pay off.
Profiles are stored locally on the device; there is no server, and nothing
leaves the machine.

> **Current limitation:** `DecisionEngine` does not consume the opponent
> estimator yet, so a linked profile changes the per-opponent estimate shown on
> screen but does not yet move the recommendation itself.

### 7. The deal: which two cards to turn up

A round opens before any move is available: every player turns two of their
twelve face-down cards over, and the highest total goes first. So the first
question the advisor answers is not "what do I play" but "which two do I
flip", handled by
[opening_flip.dart](packages/skyjo_engine/lib/src/opening_flip.dart).

The candidate set is much smaller than it looks. Before anything is revealed
every face-down cell carries the same posterior, so no choice of cells can
change *which values* you turn up — and therefore none can change your odds of
winning the deal and moving first. What's left is geometry: a column is the
only thing the rules ever join three cards by, so the 66 ways to pick two
cells out of twelve collapse into exactly two distinct openings — **both cards
in one column**, or **one card in each of two columns**. The advisor
enumerates candidates by quotienting the grid by its own symmetries (rows are
meaningless, columns are interchangeable, face-down cells within a column are
interchangeable), which yields those two automatically, and keeps working for
tables that flip one card at a time.

Each candidate is then rolled out the same way a move is, except the rollout
has to model the deal itself: the opponents flip too, one card is turned up to
start the discard pile, and the starting seat falls out of the resulting
totals rather than being given.

**What it finds is that the two openings are indistinguishable.** Across 3,200
sampled deals the gap is under 0.1 points either way, well inside its own
error bar, at two, three and four players alike. The panel says so — it names
a pair to flip, because you have to flip something, but it reports "the
alternatives are within noise" rather than dressing a coin flip up as
strategy. What it also reports is the genuinely informative number: how often
that flip leaves you first to move. That one is not a lever but it is real
information, and it swings hard once a card is known — turn up a 12 and you
start about 72% of the time, a −2 and it's about 6%.

### Cost, and why it runs off the UI thread

The search does *(candidate actions) × (sampled worlds)* full rollouts per
decision. Mid-round with a card in hand there are up to 24 candidates, so at
the default 1,600 worlds that's roughly 38,000 simulated rounds — for one piece
of advice, recomputed on every edit.

That's far too slow for the UI thread on a phone, so the app debounces
requests, coalesces them to one in-flight computation, and runs it in a
background isolate. Search depth is user-selectable: **fast** (800 worlds),
**normal** (1,600), **accurate** (3,200). More worlds means less sampling noise
between closely-ranked moves, not a different algorithm.

Measured on a Windows desktop, AOT-compiled, three players
(`tools/calibration/bin/benchmark_decision.dart`):

| Quality | Worlds | Pre-draw (13 candidates) | Post-draw (19 candidates) |
| --- | --- | --- | --- |
| Fast | 800 | 0.8 s | 1.1 s |
| Normal | 1,600 | 1.5 s | 2.2 s |
| Accurate | 3,200 | 3.0 s | 4.3 s |

A phone is several times slower than that. The wait is not felt as a freeze —
the previous recommendation stays on screen, dimmed, until the new one lands —
but on mobile it is worth dropping to **fast** if the panel feels behind you.

### Module map

| File | Responsibility |
| --- | --- |
| [deck.dart](packages/skyjo_engine/lib/src/deck.dart) | The reference deck composition. Single source of truth for every probability. |
| [game_state.dart](packages/skyjo_engine/lib/src/game_state.dart) | `PublicGameState`, grids, the sealed cell types. |
| [belief.dart](packages/skyjo_engine/lib/src/belief.dart) | Exact posterior over hidden cards. |
| [card_multiset.dart](packages/skyjo_engine/lib/src/card_multiset.dart) | Counting structure the belief pool is built on. |
| [action.dart](packages/skyjo_engine/lib/src/action.dart) | The four candidate move types. |
| [decision_engine.dart](packages/skyjo_engine/lib/src/decision_engine.dart) | PIMC search: determinize, roll out, rank. |
| [determinization.dart](packages/skyjo_engine/lib/src/determinization.dart) | Sampling one complete world from the belief pool. Shared by both searches. |
| [opening_flip.dart](packages/skyjo_engine/lib/src/opening_flip.dart) | The deal: which two cards to turn up, and who that makes the starting player. |
| [round_simulation.dart](packages/skyjo_engine/lib/src/round_simulation.dart) | The rules — turns, column removal, round end, doubling penalty. |
| [rollout_policy.dart](packages/skyjo_engine/lib/src/rollout_policy.dart) | How players act inside a rollout. |
| [policy_weights.dart](packages/skyjo_engine/lib/src/policy_weights.dart) | The six tunable knobs. |
| [opponent_model.dart](packages/skyjo_engine/lib/src/opponent_model.dart) | Rule-based read on opponents' scores and pace. |
| [score_distribution.dart](packages/skyjo_engine/lib/src/score_distribution.dart) | Distributions over grid totals. |
| [player_profile.dart](packages/skyjo_engine/lib/src/player_profile.dart) | Per-opponent behavioural stats. |
| [self_play.dart](packages/skyjo_engine/lib/src/self_play.dart) | Headless self-play, for offline calibration. |

## Building

### Prerequisites

- **Flutter SDK 3.44+** (bundles Dart 3.12+) — <https://docs.flutter.dev/get-started/install>
- **Android target**: Android SDK + a JDK 17 toolchain. `flutter doctor`
  will tell you what's missing.
- **Windows target**: Visual Studio 2022 with the *Desktop development with
  C++* workload.

Run `flutter doctor` and clear anything it flags for the target you want
before building.

### Android APK

```sh
cd apps/skyjo_advisor
flutter pub get
flutter build apk --release
```

The APK lands in `build/app/outputs/flutter-apk/app-release.apk` — from the
repo root, `apps/skyjo_advisor/build/app/outputs/flutter-apk/app-release.apk`.
To install it on a device connected over USB:

```sh
flutter install
```

Split per-ABI builds (smaller downloads, one APK per architecture):

```sh
flutter build apk --release --split-per-abi
```

> **Signing.** The release build is currently signed with the local debug
> keystore (see [android/app/build.gradle.kts](apps/skyjo_advisor/android/app/build.gradle.kts)),
> which is fine for sideloading and CI but not for Play Store distribution.
> Wire up a real keystore before publishing —
> [Flutter's signing guide](https://docs.flutter.dev/deployment/android#signing-the-app).

### Windows executable

```sh
cd apps/skyjo_advisor
flutter pub get
flutter build windows --release
```

The executable is `build/windows/x64/runner/Release/skyjo_advisor.exe` — from
the repo root,
`apps/skyjo_advisor/build/windows/x64/runner/Release/skyjo_advisor.exe`.

That whole `Release/` directory is what you ship, not just the `.exe`: it
needs the `.dll` files and the `data/` folder sitting next to it. Zip the
directory.

### Running from source

```sh
cd apps/skyjo_advisor
flutter run              # pick a device when prompted
flutter run -d windows
```

## Development

Each package resolves independently — there is no workspace file:

```sh
cd packages/skyjo_engine && dart pub get && dart test
cd tools/calibration    && dart pub get
cd apps/skyjo_advisor   && flutter pub get && flutter test
```

CI runs the engine tests plus Android and Windows build checks on every push
and pull request — see [.github/workflows/ci.yml](.github/workflows/ci.yml).

Contributions are welcome; start with [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT — see [LICENSE](./LICENSE).

Third-party dependency attributions are collected in [NOTICE.md](./NOTICE.md).

Skyjo is a game by Magilano. This project is an independent, unofficial tool
with no affiliation with or endorsement by the publisher, and ships none of
the game's artwork, rules text, or components.
