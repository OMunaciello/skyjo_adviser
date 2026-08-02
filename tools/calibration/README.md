# calibration

Offline tuning and profiling for `skyjo_engine`. Headless pure Dart — no
Flutter, no UI, nothing shipped with the app.

## Compare policy weight variants

`bin/compare_policies.dart` plays batches of self-play games between two
`PolicyWeights` configurations and reports win rate and average score for
each. Black-box comparison only: no learning, no ML dependency.

```sh
dart run bin/compare_policies.dart --list
dart run bin/compare_policies.dart --a=baseline --b=picky --games=1500
dart run bin/compare_policies.dart --round-robin --games=400
```

| Option | Default | Meaning |
| --- | --- | --- |
| `--a`, `--b` | first two variants | Which configurations to pit against each other |
| `--games` | 500 | Games per matchup |
| `--players` | 2 | Seats per game |
| `--target` | 100 | Score that ends a game |
| `--seed` | 12345 | RNG seed, so a batch is reproducible |
| `--round-robin` | — | Every variant against every other, plus standings |

To try a new weight combination, add it to the `variants` map at the top of
the script and re-run. Seating rotates between games so neither side keeps
the turn-order advantage, and ties split the win.

Win rates are **per seat**, so break-even is `1 / --players`. In the default
two-player mode the pair sums to 100%; at `--players=3` even play is 33.3%
each and the pair sums to 66.7%, since each config occupies about 1.5 of the
3 seats per game.

Each number comes with a 95% confidence interval, and the verdict line says
outright when a gap is inside the noise — a 400-game batch cannot resolve
differences below roughly 10 percentage points, so raise `--games` before
trusting a close result.

## Profile decision latency

`bin/benchmark_decision.dart` times `DecisionEngine.decide` on a
representative mid-round position at several sample counts.

```sh
dart run bin/benchmark_decision.dart
```

Note that AOT is meaningfully *slower* than warmed JIT for this workload, so
compile before quoting numbers that should represent a release build:

```sh
dart compile exe bin/benchmark_decision.dart -o build/bench.exe && ./build/bench.exe
```
