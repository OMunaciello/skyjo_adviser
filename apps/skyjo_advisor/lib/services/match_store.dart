import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/match_state.dart';
import '../models/seat.dart';

/// Persists the match in progress, so backgrounding the app or closing it
/// mid-round loses nothing — a real game keeps going regardless of what the
/// phone is doing.
class MatchStore {
  static const String storageKey = 'skyjo_advisor.match.v1';

  final SharedPreferencesAsync _prefs;

  MatchStore([SharedPreferencesAsync? prefs])
    : _prefs = prefs ?? SharedPreferencesAsync();

  Future<void> save(MatchState match) =>
      _prefs.setString(storageKey, jsonEncode(match.toJson()));

  /// The saved match, or `null` if there is none or it cannot be read.
  Future<MatchState?> load() async {
    final raw = await _prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = (jsonDecode(raw) as Map<Object?, Object?>)
          .cast<String, Object?>();
      return MatchState.fromJson(decoded);
    } on Object {
      // A match saved by an older, incompatible build is not worth
      // recovering — the user can re-enter the table in a few taps.
      await clear();
      return null;
    }
  }

  Future<void> clear() => _prefs.remove(storageKey);

  /// Remembers the seating for next time, so setting up the same table
  /// again is a single tap rather than a re-entry of every name.
  Future<void> saveRoster(List<Seat> seats) => _prefs.setString(
    rosterKey,
    jsonEncode([for (final seat in seats) seat.toJson()]),
  );

  /// The roster of the last match started, or `null` if there isn't one.
  Future<List<Seat>?> loadRoster() async {
    final raw = await _prefs.getString(rosterKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as List<Object?>;
      final seats = [
        for (final entry in decoded)
          Seat.fromJson((entry as Map<Object?, Object?>).cast<String, Object?>()),
      ];
      return seats.length >= 2 ? seats : null;
    } on Object {
      return null;
    }
  }

  static const String rosterKey = 'skyjo_advisor.roster.v1';
}
