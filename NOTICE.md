# Notices and attributions

Skyjo Advisor
Copyright (c) 2026 Alexandre Fuilla-Weishaupt

This product is licensed under the MIT License — see [LICENSE](./LICENSE).

The sections below cover third-party material redistributed in, or bundled
with, builds of this application.

## Summary of obligations

| Component | License | What it requires of us |
| --- | --- | --- |
| Flutter SDK, and every Dart package we depend on except the one below | BSD-3-Clause | Binary distributions must reproduce the copyright notice, the conditions, and the disclaimer in the accompanying documentation or materials. This file plus the in-app licence listing does that. |
| `material_color_utilities` | Apache-2.0 | Include a copy of the licence with any distribution. It ships no `NOTICE` file, so there is nothing further to propagate. |
| Material Icons font, Roboto (bundled by the Flutter engine) | Apache-2.0 | Same — licence text must accompany the distribution. |

No dependency uses a copyleft licence (GPL/LGPL/AGPL/MPL), and none imposes
terms incompatible with releasing this project under MIT.

## In-app licence listing

Flutter aggregates the licence text of the framework, the engine (including
its own third-party components such as Skia, ICU, HarfBuzz and the bundled
fonts) and every package in the dependency graph through `LicenseRegistry`.
Surfacing it in the app satisfies the "reproduce in the materials provided
with the distribution" clause for the whole graph at once:

```dart
showLicensePage(
  context: context,
  applicationName: 'Skyjo Advisor',
  applicationLegalese: '© 2026 Alexandre Fuilla-Weishaupt',
);
```

> **Status: not yet wired up.** The app has no About / Licences entry at the
> time of writing. It should get one — an item in the game screen's overflow
> menu is enough — before binaries are distributed to anyone.

## Direct dependencies

| Package | License | Copyright |
| --- | --- | --- |
| [flutter](https://github.com/flutter/flutter) (SDK) | BSD-3-Clause | 2014 The Flutter Authors |
| [flutter_test](https://github.com/flutter/flutter) (SDK) | BSD-3-Clause | 2014 The Flutter Authors |
| [shared_preferences](https://pub.dev/packages/shared_preferences) | BSD-3-Clause | 2013 The Flutter Authors |
| [shared_preferences_platform_interface](https://pub.dev/packages/shared_preferences_platform_interface) | BSD-3-Clause | 2013 The Flutter Authors |
| [flutter_lints](https://pub.dev/packages/flutter_lints) | BSD-3-Clause | 2013 The Flutter Authors |
| [lints](https://pub.dev/packages/lints) | BSD-3-Clause | 2021 the Dart project authors |
| [test](https://pub.dev/packages/test) | BSD-3-Clause | the Dart project authors |

## Transitive dependencies

All transitive packages in `apps/skyjo_advisor/pubspec.lock` are BSD-3-Clause,
copyright The Flutter Authors, the Dart project authors, or Google Inc., with
one exception:

| Package | License | Copyright |
| --- | --- | --- |
| [material_color_utilities](https://pub.dev/packages/material_color_utilities) | Apache-2.0 | Google LLC |

The authoritative list is the lockfile; regenerate this section if the
dependency graph changes:

```sh
cd apps/skyjo_advisor && flutter pub deps --style=compact
```

## Platform scaffolding

`apps/skyjo_advisor/android/` and `apps/skyjo_advisor/windows/` are generated
from the Flutter project templates (`flutter create`), which Flutter licenses
under BSD-3-Clause, copyright 2014 The Flutter Authors. Those directories have
been modified for this project.

## The game itself

Skyjo is a card game published by Magilano. This project is an independent,
unofficial advisor tool: it is not affiliated with, endorsed by, or sponsored
by the publisher, and it redistributes none of the game's artwork, rules text,
trade dress, or components. The only game data in this repository is the deck's
numeric composition in
[`kReferenceDeckComposition`](packages/skyjo_engine/lib/src/deck.dart), a fact
about the physical deck rather than a copyrightable expression. "Skyjo" is used
here only to identify the game the tool assists with.
