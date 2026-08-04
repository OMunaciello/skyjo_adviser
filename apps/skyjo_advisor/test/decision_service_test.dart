import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:skyjo_advisor/services/decision_service.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

/// Waits for the service to finish whatever it was asked for.
///
/// These are real isolates and real timers rather than fakes: the isolate
/// hop is the whole point of the class, and it is the part a widget test
/// with a stubbed service can never exercise.
Future<void> settled(DecisionService service) {
  final done = Completer<void>();
  void listener() {
    if (service.isBusy) return;
    if (service.decision != null ||
        service.openingFlip != null ||
        service.error != null) {
      if (!done.isCompleted) done.complete();
    }
  }

  service.addListener(listener);
  return done.future
      .timeout(const Duration(seconds: 90))
      .whenComplete(() => service.removeListener(listener));
}

PublicGameState freshTable({int players = 2}) => PublicGameState(
  grids: [for (var p = 0; p < players; p++) PlayerGrid.allHidden()],
);

void main() {
  test('an opening-flip request comes back ranked', () async {
    final service = DecisionService()..quality = SearchQuality.fast;
    addTearDown(service.dispose);

    service.requestOpeningFlip(freshTable());
    await settled(service);

    expect(service.error, isNull);
    expect(service.openingFlip, isNotNull);
    // One candidate per column shape, and it had to cross an isolate to get
    // here, so the whole result graph is send-safe.
    expect(service.openingFlip!.evaluations, hasLength(2));
    expect(
      service.openingFlip!.best.samples,
      SearchQuality.fast.openingFlipSamples,
    );
    // A deal recommendation is not a move; nothing should be offering one.
    expect(service.decision, isNull);
  });

  test('asking for a move drops the deal recommendation', () async {
    final service = DecisionService()..quality = SearchQuality.fast;
    addTearDown(service.dispose);

    service.requestOpeningFlip(freshTable());
    await settled(service);
    expect(service.openingFlip, isNotNull);

    // A table where the deal is done, so a move is the live question.
    service.request(
      PublicGameState(
        grids: [
          for (var p = 0; p < 2; p++)
            PlayerGrid(
              cells: [
                RevealedGridCell(p + 1),
                RevealedGridCell(p + 3),
                for (var i = 2; i < kGridSize; i++) const HiddenGridCell(),
              ],
            ),
        ],
        discardPile: const [7],
      ),
    );
    await settled(service);

    expect(service.error, isNull);
    expect(service.decision, isNotNull);
    // The two are mutually exclusive: only one of them can apply at a time,
    // and a stale one left behind would show the wrong panel.
    expect(service.openingFlip, isNull);
  });

  test('clear drops both faces of the recommendation', () async {
    final service = DecisionService()..quality = SearchQuality.fast;
    addTearDown(service.dispose);

    service.requestOpeningFlip(freshTable());
    await settled(service);
    expect(service.openingFlip, isNotNull);

    service.clear();

    expect(service.openingFlip, isNull);
    expect(service.decision, isNull);
    expect(service.error, isNull);
  });
}
