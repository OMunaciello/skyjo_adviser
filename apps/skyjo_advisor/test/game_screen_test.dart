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
///
/// [openingFlip] is canned rather than computed, so the deal-time face of
/// the screen can be driven without sampling a single world.
class _IdleDecisionService extends DecisionService {
  _IdleDecisionService({this.openingFlip});

  /// A final field satisfies the inherited getter, so the canned value is
  /// all this fake needs to stand in for a completed search.
  @override
  final OpeningFlipDecision? openingFlip;

  @override
  void request(PublicGameState state) {}

  @override
  void requestOpeningFlip(PublicGameState state) {}
}

/// Turns two cards face up for every seat, which is what ends the deal.
///
/// Seat 0 is dealt the highest total on purpose, so play starts with the
/// user unless a test moves it.
void completeDeal(MatchState match) {
  for (var p = 0; p < match.playerCount; p++) {
    match.editCell(p, 0, RevealedGridCell(p == 0 ? 11 : 1));
    match.editCell(p, 1, RevealedGridCell(p == 0 ? 12 : 2));
  }
}

void main() {
  late ProfileStore profiles;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync
        .empty();
    profiles = await ProfileStore.open();
  });

  Future<MatchState> pumpGame(
    WidgetTester tester, {
    int players = 3,
    bool dealt = true,
    OpeningFlipDecision? openingFlip,
  }) async {
    final match = MatchState(
      seats: [
        const Seat(name: 'Me'),
        for (var i = 1; i < players; i++) Seat(name: 'P$i'),
      ],
    );
    if (dealt) completeDeal(match);
    await tester.pumpWidget(
      MaterialApp(
        home: GameScreen(
          match: match,
          profiles: profiles,
          onNewMatch: () {},
          decisions: _IdleDecisionService(openingFlip: openingFlip),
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

  testWidgets('a fresh table asks for the deal, not for a move', (
    tester,
  ) async {
    await pumpGame(tester, dealt: false);

    expect(find.text('THE DEAL'), findsOneWidget);
    expect(find.textContaining('turn 2 of your cards face up'), findsOneWidget);
    // No move is legal until the opening cards are up.
    expect(find.text('Draw from deck'), findsNothing);
    expect(find.text('YOUR MOVE'), findsNothing);
  });

  testWidgets('the deal recommendation names both cells', (tester) async {
    await pumpGame(
      tester,
      dealt: false,
      openingFlip: OpeningFlipDecision(
        evaluations: [
          OpeningFlipEvaluation(
            flip: OpeningFlip(const [0, 4]),
            expectedOwnScore: 18.5,
            expectedScoreDifferential: 1.5,
            differentialStandardError: 0.3,
            startProbability: 0.34,
            samples: 6400,
          ),
        ],
        margin: 0.04,
        marginStandardError: 0.3,
      ),
    );

    expect(find.text('Turn up R1C1 and R2C1'), findsOneWidget);
    expect(find.textContaining('both in one column'), findsOneWidget);
    expect(find.textContaining('you start 34%'), findsOneWidget);
    // The margin is inside its own error bar, and the panel has to say so
    // rather than presenting a coin flip as a recommendation.
    expect(find.textContaining('within noise'), findsOneWidget);
  });

  testWidgets('once everyone has flipped, the deal bar goes away', (
    tester,
  ) async {
    final match = await pumpGame(tester, dealt: false);
    expect(find.text('THE DEAL'), findsOneWidget);

    completeDeal(match);
    await tester.pump();

    expect(find.text('THE DEAL'), findsNothing);
    expect(find.text('YOUR MOVE'), findsOneWidget);
  });

  testWidgets('tapping a cell opens the pad and sets that cell', (
    tester,
  ) async {
    final match = await pumpGame(tester, dealt: false);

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

    expect(find.text('P1\'s turn'), findsWidgets);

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
