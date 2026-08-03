# Skyjo Advisor

[![CI](https://github.com/afuillaweishaupt/skyjobot/actions/workflows/ci.yml/badge.svg)](https://github.com/afuillaweishaupt/skyjobot/actions/workflows/ci.yml)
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

## Get the app

One Flutter codebase, two targets. Neither is on a store yet, so there are two
ways to get a binary: download the artifact CI built, or build it yourself.

| Platform | Direct path to the built app |
| --- | --- |
| **Android** | `apps/skyjo_advisor/build/app/outputs/flutter-apk/app-release.apk` |
| **Windows** | `apps/skyjo_advisor/build/windows/x64/runner/Release/skyjo_advisor.exe` |

Those are the paths after a local release build — see [Building](#building)
for the commands that produce them.

**Without building anything**, every green CI run attaches both:
[Actions](https://github.com/afuillaweishaupt/skyjobot/actions/workflows/ci.yml)
→ newest run → *Artifacts* → `skyjo-advisor-apk` or `skyjo-advisor-windows`.
GitHub serves artifacts as `.zip`, so unzip before installing. Note the APK is
signed with a debug keystore, and artifacts expire after 90 days.

> **Windows: take the whole folder.** `skyjo_advisor.exe` will not start on its
> own — it needs the `.dll` files and the `data/` directory that sit beside it
> in `Release/`. Copy or zip the entire directory, not just the executable.

The platform projects themselves live in
[apps/skyjo_advisor/android/](apps/skyjo_advisor/android/) and
[apps/skyjo_advisor/windows/](apps/skyjo_advisor/windows/); everything above
`build/` is generated and git-ignored.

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
2. **Deal** — tap in the two cards each player turns face-up, and the two of
   your own.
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

## How the advice is computed

Skyjo has hidden information, but — unlike poker — none of it is *chosen*.
Hidden card values are dealt at random, so opponents cannot bluff about what
their face-down cards are worth. That single observation is what keeps this
tractable without any machine learning.

### 1. Belief state: an exact posterior, not an estimate

A Skyjo deck has a fixed, public composition: 5×(−2), 10×(−1), 15×(0), and
10 copies each of 1–12 — 150 cards. Everything visible at the table (face-up
cells in every grid, the whole discard pile, the card in your hand) is
subtracted from that multiset. What's left is the pool of unknown cards.

Conditional on what's visible, the assignment of remaining values to remaining
hidden positions is a uniformly random permutation. So the marginal
distribution over *any* single face-down cell — yours or an opponent's — is
exactly the normalised remaining pool. No approximation, no sampling, no
per-cell conditioning. See
[belief.dart](packages/skyjo_engine/lib/src/belief.dart).

The reference composition lives in one editable constant,
[`kReferenceDeckComposition`](packages/skyjo_engine/lib/src/deck.dart) — some
printings have been reported to differ, and nothing else in the engine
hard-codes deck contents.

### 2. Search: Monte Carlo determinization (PIMC)

Knowing the distribution isn't the same as knowing the move. To rank moves,
the engine runs **Perfect Information Monte Carlo**:

1. Sample a complete assignment of hidden cards consistent with the belief
   state — a "determinized world" where every card is known.
2. In that world, play each candidate move out to the end of the round.
3. Repeat across a few hundred worlds and average the terminal scores.

Rounds are short (at most ~12 turns per player), so full rollouts are cheap
and no learned value function is needed to cut the search depth.

Two details that matter for advice quality:

- **Paired sampling.** Every candidate action is evaluated against the *same*
  sampled worlds and the *same* policy random stream (common random numbers).
  The comparison between two similar moves is therefore paired, which removes
  most of the sampling noise that would otherwise swamp a real but small
  difference.
- **Ranking by differential, not raw score.** Actions are ordered by expected
  *(own score − best opponent score)*, so a slightly worse absolute score
  still wins if it hurts the leader more.

See [decision_engine.dart](packages/skyjo_engine/lib/src/decision_engine.dart).

### 3. Rollout policy: a handful of named weights

Inside a rollout, all players act under a heuristic policy driven by six
tunable, documented weights — how much a face-down cell is worth, how much a
completed column is worth, when to take the discard, and so on. Not a neural
network; just numbers a black-box parameter search can perturb. See
[policy_weights.dart](packages/skyjo_engine/lib/src/policy_weights.dart).

The defaults are risk-neutral except `hiddenCellWeight`, which self-play
calibration puts on a broad plateau around 0.65. You can re-run that search
yourself:

```sh
cd tools/calibration
dart pub get
dart run bin/compare_policies.dart --round-robin --games=400
```

### 4. Opponents and profiles

Multiplayer is approximated max-n style — optimise your own outcome against
modelled opponents rather than solving a full equilibrium. The opponent model
is rule-based today: from visible cards it estimates each opponent's likely
current score and how many turns they need before they can close the round.
It's pluggable, so saved [`PlayerProfile`](packages/skyjo_engine/lib/src/player_profile.dart)
stats (pace, closing-risk bias) can specialise it per real, recurring
opponent. Profiles are stored locally on the device — there is no server.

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

The APK lands in `build/app/outputs/flutter-apk/app-release.apk`. To install
it on a device connected over USB:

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

The result is in `build/windows/x64/runner/Release/`. That whole directory is
what you ship: `skyjo_advisor.exe` needs the `.dll` files and the `data/`
folder sitting next to it. Zip the directory, don't copy out the `.exe`
alone.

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
