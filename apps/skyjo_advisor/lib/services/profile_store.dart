import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

/// Locally persisted list of recurring opponents.
///
/// [PlayerProfile] is a pure value object by design — the engine's own
/// documentation puts persistence in the UI layer — so this is where saving
/// and loading live. A profile's [PlayerProfile.name] is its key, so names
/// are kept unique.
class ProfileStore extends ChangeNotifier {
  static const String storageKey = 'skyjo_advisor.profiles.v1';

  final SharedPreferencesAsync _prefs;
  List<PlayerProfile> _profiles;

  ProfileStore._(this._prefs, this._profiles);

  /// Loads the saved profiles, or starts empty if none exist yet.
  static Future<ProfileStore> open([SharedPreferencesAsync? prefs]) async {
    final store = prefs ?? SharedPreferencesAsync();
    final raw = await store.getString(storageKey);
    return ProfileStore._(store, _decode(raw));
  }

  List<PlayerProfile> get profiles => List.unmodifiable(_profiles);

  bool get isEmpty => _profiles.isEmpty;

  PlayerProfile? byName(String name) {
    for (final profile in _profiles) {
      if (profile.name == name) return profile;
    }
    return null;
  }

  /// Creates or updates [profile].
  ///
  /// Pass [replacing] when renaming, so the old entry is replaced in place
  /// instead of leaving a duplicate under the previous name.
  Future<void> save(PlayerProfile profile, {String? replacing}) async {
    final key = replacing ?? profile.name;
    final index = _profiles.indexWhere((p) => p.name == key);
    final next = List<PlayerProfile>.of(_profiles);
    if (index >= 0) {
      next[index] = profile;
    } else {
      next.add(profile);
    }
    // A rename could collide with another existing profile; keep the one
    // just saved and drop the stale duplicate.
    final seen = <String>{};
    _profiles = [
      for (final p in next.reversed)
        if (seen.add(p.name)) p,
    ].reversed.toList();
    await _persist();
  }

  Future<void> delete(String name) async {
    _profiles = [
      for (final p in _profiles)
        if (p.name != name) p,
    ];
    await _persist();
  }

  Future<void> _persist() async {
    await _prefs.setString(
      storageKey,
      jsonEncode([for (final p in _profiles) p.toJson()]),
    );
    notifyListeners();
  }

  static List<PlayerProfile> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<Object?>;
      return [
        for (final entry in decoded)
          PlayerProfile.fromJson(
            (entry as Map<Object?, Object?>).cast<String, Object?>(),
          ),
      ];
    } on Object {
      // Corrupt storage should not brick the app; start clean instead.
      return [];
    }
  }
}
