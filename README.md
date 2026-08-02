# Skyjo Advisor

An advisor / decision-support app for the physical card game
[Skyjo](https://fr.wikipedia.org/wiki/Skyjo): enter what you observe at the
table (your grid, opponents' revealed cards, the discard pile, your drawn
card) and get the statistically optimal move.

Targets: Android and Windows.

> Work in progress — detailed setup, build instructions, and an explanation
> of the algorithm are coming in a later phase.

## Layout

| Path | What it is |
| --- | --- |
| [packages/skyjo_engine/](packages/skyjo_engine/) | Pure Dart engine — deck model, belief tracking, decision search. No Flutter dependency. |
| [apps/skyjo_advisor/](apps/skyjo_advisor/) | Flutter app (Android + Windows), depends on the engine by path. |
| [tools/calibration/](tools/calibration/) | Headless Dart scripts for offline heuristic tuning. |

See [CLAUDE.md](CLAUDE.md) for the full design rationale.

## Developing

Requires the Flutter SDK (3.44+). Each package resolves independently:

```sh
cd packages/skyjo_engine && dart pub get && dart test
cd tools/calibration    && dart pub get
cd apps/skyjo_advisor   && flutter pub get && flutter test
```

Building the app additionally needs the Android SDK (Android target) and
Visual Studio 2022 with the "Desktop development with C++" workload
(Windows target).

## License

MIT — see [LICENSE](./LICENSE).

