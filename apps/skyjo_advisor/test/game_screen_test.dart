import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:skyjo_advisor/models/match_state.dart';
import 'package:skyjo_advisor/models/seat.dart';
import 'package:skyjo_advisor/services/decision_service.dart';
import 'package:skyjo_advisor/services/profile_store.dart';
import 'package:skyjo_advisor/ui/game_screen.dart';
import 'package:skyjo_advisor/ui/widgets/value_pad.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

/// Stands in for the real search so the widget tests never start a rollout
/// isolate; the screen's layout and entry flow are what is under test here.
class _IdleDecisionService extends DecisionService {
  @override
  void request(PublicGameState state) {}
}

void main() {
  late ProfileStore profiles;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync
        .empty();
    profiles = await ProfileStore.open();
  });

  Future<MatchState> pumpGame(WidgetTester tester, {int players = 3}) async {
    final match = MatchState(
      seats: [
        const Seat(name: 'Me'),
        for (var i = 1; i < players; i++) Seat(name: 'P$i'),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GameScreen(
          match: match,
          profiles: profiles,
          onNewMatch: () {},
          decisions: _IdleDecisionService(),
        ),
      ),
    );
    return match;
  }

  testWidgets('renders every seat and the turn bar', (tester) async {
    await pumpGame(tester);

    expect(find.text('Me'), findsOneWidget);
    expect(find.text('P1'), findsOneWidget);
    expect(find.text('P2'), findsOneWidget);
    expect(find.text('Round 1'), findsOneWidget);
    expect(find.text('YOUR MOVE'), findsOneWidget);
    expect(find.text('Draw from deck'), findsOneWidget);
    // No discard to take on the very first turn of a round.
    expect(find.text('Discard empty'), findsOneWidget);
  });

  testWidgets('tapping a cell opens the pad and sets that cell', (
    tester,
  ) async {
    final match = await pumpGame(tester);

    await tester.tap(find.text('?').first);
    await tester.pump();
    expect(find.textContaining('Me · R1C1'), findsOneWidget);

    await tester.tap(
      find.descendant(of: find.byType(ValuePad), matching: find.text('-2')),
    );
    await tester.pump();

    expect(match.gridOf(0).cells[0], isA<RevealedGridCell>());
    expect((match.gridOf(0).cells[0] as RevealedGridCell).value, -2);
  });

  testWidgets('logging an opponent taking the discard takes two taps', (
    tester,
  ) async {
    final match = await pumpGame(tester);
    match.pushDiscard(7);
    match.editCell(1, 0, const RevealedGridCell(9));
    match.setCurrentPlayer(1);
    await tester.pump();

    expect(find.text('LOG THEIR TURN'), findsOneWidget);

    // Tap one: the turn shape.
    await tester.tap(find.text('Took discard'));
    await tester.pump();
    expect(find.textContaining('Tap the cell'), findsOneWidget);

    // Tap two: the target cell. Both sides of the swap are already known,
    // so no value has to be typed.
    await tester.tap(find.text('9'));
    await tester.pump();

    expect((match.gridOf(1).cells[0] as RevealedGridCell).value, 7);
    expect(match.discardTop, 9);
    expect(match.currentPlayerIndex, 2);
  });

  testWidgets('the advice panel names whoever is on turn', (tester) async {
    final match = await pumpGame(tester);
    match.setCurrentPlayer(2);
    await tester.pump();

    expect(find.text('P2\'s turn'), findsWidgets);
  });
}
