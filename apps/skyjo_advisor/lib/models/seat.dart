import 'package:flutter/foundation.dart';

/// One seat at the table for the duration of a match.
///
/// Seat 0 is always the user (see [MatchState.myIndex]). A seat may be
/// linked to a saved [PlayerProfile] by name, or be an ad-hoc one-off
/// player with no profile.
@immutable
class Seat {
  /// Display name shown above this player's grid.
  final String name;

  /// Name of the linked [PlayerProfile], or `null` for an unprofiled
  /// player. Profile names are unique, so the name doubles as the key.
  final String? profileName;

  const Seat({required this.name, this.profileName});

  Map<String, Object?> toJson() => {'name': name, 'profileName': profileName};

  factory Seat.fromJson(Map<String, Object?> json) => Seat(
    name: json['name'] as String,
    profileName: json['profileName'] as String?,
  );

  @override
  bool operator ==(Object other) =>
      other is Seat && other.name == name && other.profileName == profileName;

  @override
  int get hashCode => Object.hash(name, profileName);
}
