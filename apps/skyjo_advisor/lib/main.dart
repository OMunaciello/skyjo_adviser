import 'dart:async';

import 'package:flutter/material.dart';

import 'models/match_state.dart';
import 'models/seat.dart';
import 'services/match_store.dart';
import 'services/profile_store.dart';
import 'ui/game_screen.dart';
import 'ui/setup_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final profiles = await ProfileStore.open();
  final matchStore = MatchStore();
  runApp(
    SkyjoAdvisorApp(
      profiles: profiles,
      matchStore: matchStore,
      initialMatch: await matchStore.load(),
      initialRoster: await matchStore.loadRoster(),
    ),
  );
}

class SkyjoAdvisorApp extends StatefulWidget {
  const SkyjoAdvisorApp({
    super.key,
    required this.profiles,
    required this.matchStore,
    this.initialMatch,
    this.initialRoster,
  });

  final ProfileStore profiles;
  final MatchStore matchStore;

  /// A match recovered from storage, resumed straight away — reopening the
  /// app mid-round should put you back at the table, not at setup.
  final MatchState? initialMatch;

  /// Seating of the previous match, prefilled into setup.
  final List<Seat>? initialRoster;

  @override
  State<SkyjoAdvisorApp> createState() => _SkyjoAdvisorAppState();
}

class _SkyjoAdvisorAppState extends State<SkyjoAdvisorApp> {
  static const Duration _saveDebounce = Duration(milliseconds: 400);

  MatchState? _match;
  List<Seat>? _roster;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    _roster = widget.initialRoster;
    _attach(widget.initialMatch);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _match?.removeListener(_scheduleSave);
    _match?.dispose();
    super.dispose();
  }

  void _attach(MatchState? match) {
    _match?.removeListener(_scheduleSave);
    _match?.dispose();
    _match = match;
    _match?.addListener(_scheduleSave);
  }

  /// Coalesces the writes from a burst of edits into one.
  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDebounce, () {
      final match = _match;
      if (match != null) unawaited(widget.matchStore.save(match));
    });
  }

  void _startMatch(List<Seat> seats) {
    final match = MatchState(seats: seats);
    setState(() {
      _roster = seats;
      _attach(match);
    });
    unawaited(widget.matchStore.saveRoster(seats));
    unawaited(widget.matchStore.save(match));
  }

  void _endMatch() {
    setState(() => _attach(null));
    _saveTimer?.cancel();
    unawaited(widget.matchStore.clear());
  }

  @override
  Widget build(BuildContext context) {
    final match = _match;

    return MaterialApp(
      title: 'Skyjo Advisor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.dark,
        ),
      ),
      home: match == null
          ? SetupScreen(
              profiles: widget.profiles,
              lastRoster: _roster,
              onStart: _startMatch,
            )
          : GameScreen(
              key: ValueKey(match),
              match: match,
              profiles: widget.profiles,
              onNewMatch: _endMatch,
            ),
    );
  }
}
