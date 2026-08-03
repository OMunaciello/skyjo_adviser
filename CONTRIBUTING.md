# Contributing to Skyjo Advisor

Thanks for taking an interest. This is a small project with a deliberately
narrow scope, so the most useful thing you can do before writing code is read
[CLAUDE.md](CLAUDE.md) — it records the architecture decisions and, just as
importantly, what this project has decided *not* to be.

## Scope: what belongs here

Skyjo Advisor helps a human play a physical game of Skyjo. It is not a Skyjo
implementation. These are out of scope for v1 and a pull request adding them
will be declined regardless of quality:

- A digital opponent, auto-play, or a playable game mode.
- Deep learning, neural networks, or any training pipeline.
- iOS, web, macOS, or Linux targets.
- A backend or server component — everything stays local to the device.

Everything else is fair game. If you're unsure whether an idea fits, open an
issue before building it.

## Getting set up

You need the **Flutter SDK 3.44+** (which bundles Dart 3.12+). The three
packages resolve independently — there is no workspace file, so run `pub get`
in each one you touch:

```sh
cd packages/skyjo_engine && dart pub get && dart test
cd tools/calibration    && dart pub get
cd apps/skyjo_advisor   && flutter pub get && flutter test
```

Platform-specific build prerequisites are in the
[README](README.md#prerequisites).

## Repository layout

| Path | Rules of engagement |
| --- | --- |
| `packages/skyjo_engine/` | Pure Dart. **Must never import `package:flutter/...`** — it has to stay runnable headless from tests and from the calibration harness. Correctness matters most here; test accordingly. |
| `apps/skyjo_advisor/` | Flutter app. Depends on the engine by path. UI only — game logic belongs in the engine. |
| `tools/calibration/` | Headless Dart scripts for offline tuning. Not shipped with the app. |

If you find yourself writing game logic in the app, that's a signal it belongs
in the engine instead. The dividing line: the engine decides *what the right
move is*, the app decides *how to ask for input and show the answer*.

## Coding conventions

- **[Effective Dart](https://dart.dev/effective-dart) style throughout.**
- **Lints.** `skyjo_engine` and `tools/calibration` use
  `package:lints/recommended.yaml`; the app uses `package:flutter_lints`. The
  engine is Flutter-free by design, so it can't depend on `flutter_lints` —
  don't "fix" that by adding the dependency.
- **Formatting.** Run `dart format` over the files you touch before
  committing. The repo isn't uniformly formatted yet, so please don't reformat
  files your change doesn't otherwise touch — a whole-repo reformat belongs in
  its own commit, not buried in a feature PR.
- **Analysis must be clean.** `dart analyze` (or `flutter analyze` in the app)
  should report nothing. Don't silence a lint with `// ignore:` unless you can
  explain why in a comment right there.
- **The engine is immutable / pure-function style where practical.** Value
  objects with `const` constructors, `copyWith`, and real `==`/`hashCode`.
  Avoid mutable global state; pass a `Random` in rather than reaching for a
  global one, so tests and calibration runs stay reproducible.
- **Comments explain *why*, not *what*.** The existing code documents the
  reasoning behind non-obvious choices (why `hiddenCellWeight` defaults to
  0.65, why removed cells aren't counted twice in the belief pool). Match that
  density — a comment restating the line below it is noise, but a comment
  saving the next reader an hour is worth writing.
- **Public API gets doc comments.** Anything exported from
  `lib/skyjo_engine.dart` should say what it does and what it throws.

## Tests

Write tests for engine logic **as you go, not as an afterthought**. The engine
is where a subtle bug produces confidently wrong advice at the table, which is
worse than no advice at all. UI code can be lighter on tests.

```sh
cd packages/skyjo_engine && dart test
cd apps/skyjo_advisor    && flutter test
```

Things worth testing in the engine: probability and scoring arithmetic,
round-end and doubling-penalty rules, column elimination, belief updates after
each kind of observation, and any state that could go inconsistent (more
copies of a card observed than exist in the deck, for instance).

Search results are stochastic. If you assert on a `DecisionEngine` outcome,
pass a seeded `Random` and assert something that actually holds — a ranking, a
bound, a sanity property — not an exact float.

## Changing the algorithm

The architecture in CLAUDE.md was chosen deliberately: exact Bayesian belief
tracking plus PIMC search, no learned model. Don't relitigate it in a pull
request — open an issue and make the case first.

Tuning within that architecture is welcome, but **back it with numbers**. The
calibration harness exists for exactly this:

```sh
cd tools/calibration
dart run bin/compare_policies.dart --a=baseline --b=your_variant --games=1500
```

Win rates come with 95% confidence intervals, and a 400-game batch cannot
resolve differences below roughly 10 percentage points. Raise `--games` before
trusting a close result, and quote the batch size and seed in your PR
description. If a change makes decisions slower, run
`dart run bin/benchmark_decision.dart` and say what it cost — advice has to
arrive fast enough to be useful mid-turn.

## Commits and pull requests

- Clear, meaningful commit messages. No rigid convention required — a summary
  line that says what changed and why is enough.
- **Don't bundle unrelated changes in one commit.** A refactor and a bug fix
  are two commits.
- Keep pull requests focused. One idea per PR reviews far faster than five.
- Make sure CI is green: engine tests, static analysis, and the Android +
  Windows build checks all run on every push and PR
  ([.github/workflows/ci.yml](.github/workflows/ci.yml)). Formatting is not
  gated — see the note above.

## Cutting a release (maintainers)

Pushing a tag is the whole procedure:

```sh
git tag v0.1.0 && git push origin v0.1.0
```

[.github/workflows/release.yml](.github/workflows/release.yml) builds both
targets, attaches `skyjo-advisor-android.apk` and
`skyjo-advisor-windows-x64.zip` to a GitHub Release, and publishes it. The
asset filenames carry no version on purpose, so that
`/releases/latest/download/<asset>` stays a permanent direct download link;
the version lives in the release title instead.

## Reporting bugs

For bad advice — the interesting kind of bug — please include enough to
reproduce the position: player count, each grid's face-up cards, the discard
top, the drawn card if any, what the app recommended, and what you expected
instead. A screenshot of the "All candidate moves" screen is ideal, since it
shows the expected scores the ranking was based on.

## License

By contributing, you agree that your contributions are licensed under the
[MIT License](LICENSE) that covers this project.
