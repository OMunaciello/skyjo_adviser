# skyjo_advisor

The Flutter front end of [Skyjo Advisor](../../README.md) — Android and
Windows. It collects what you can see at a real table and shows what
[`skyjo_engine`](../../packages/skyjo_engine) recommends.

Game logic does not live here. If you're about to compute a probability or a
score in this package, it belongs in the engine instead.

## Running and building

```sh
flutter pub get
flutter run              # pick a device when prompted
flutter run -d windows

flutter build apk --release      # → build/app/outputs/flutter-apk/
flutter build windows --release  # → build/windows/x64/runner/Release/
```

Prerequisites and packaging notes are in the
[root README](../../README.md#building).

## Structure

| Path | What it holds |
| --- | --- |
| [lib/main.dart](lib/main.dart) | App entry point; owns the match state and its debounced persistence. |
| [lib/models/](lib/models/) | `MatchState`, `Seat`, `TurnEntry` — the app's own view of a match in progress, translated into the engine's `PublicGameState` at decision time. |
| [lib/services/](lib/services/) | `DecisionService` (runs the engine off the UI thread), `MatchStore` and `ProfileStore` (local persistence via `shared_preferences`). |
| [lib/ui/](lib/ui/) | Screens: setup, game table, all-candidate-moves detail, profiles. |
| [lib/ui/widgets/](lib/ui/widgets/) | Grid, opponent strip, card chips, value pad, advice panel. |

## Notes for contributors

- **The engine is slow enough to matter.** `DecisionEngine.decide` plays every
  candidate move out across hundreds of sampled worlds. `DecisionService`
  debounces requests, coalesces them to one in-flight computation, and runs it
  in a background isolate. Keep it that way — calling the engine directly from
  a widget will jank the UI on a phone.
- **Stale advice beats no advice.** While a new result computes, the previous
  one stays on screen flagged as stale rather than blanking the panel. A
  recommendation a few edits out of date is still useful at the table.
- **A match survives app restart.** Reopening mid-round puts you back at the
  table, not at setup. If you change `MatchState`, check that
  `MatchStore` still round-trips it.
- **Search quality is user-selectable** — fast / normal / accurate, 150 / 300 /
  800 sampled worlds. Anything that slows down a decision is felt three times
  over at the top setting.

Tests: `flutter test`. UI tests are lighter than the engine's by design —
correctness lives in [`skyjo_engine`](../../packages/skyjo_engine), and that's
where new logic should be tested. See [CONTRIBUTING.md](../../CONTRIBUTING.md).
