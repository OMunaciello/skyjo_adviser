import 'dart:convert';

import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

void main() {
  group('PlayerProfile construction', () {
    test('newProfile starts with no observed data', () {
      final profile = PlayerProfile.newProfile('Alex');

      expect(profile.name, 'Alex');
      expect(profile.roundsObserved, 0);
      expect(profile.averageTurnsToClose, isNull);
      expect(profile.closingRiskBias, 0.0);
    });
  });

  group('copyWith', () {
    test('changes only the named fields', () {
      final base = PlayerProfile.newProfile('Alex');

      final updated = base.copyWith(
        roundsObserved: 12,
        averageTurnsToClose: 5.5,
      );

      expect(updated.name, 'Alex');
      expect(updated.roundsObserved, 12);
      expect(updated.averageTurnsToClose, 5.5);
      expect(updated.closingRiskBias, 0.0);
    });

    test('clearAverageTurnsToClose resets it to null', () {
      final withData = PlayerProfile.newProfile(
        'Alex',
      ).copyWith(roundsObserved: 3, averageTurnsToClose: 4.0);

      final cleared = withData.copyWith(clearAverageTurnsToClose: true);

      expect(cleared.averageTurnsToClose, isNull);
      expect(cleared.roundsObserved, 3);
    });
  });

  group('equality', () {
    test('profiles with identical fields compare equal', () {
      const a = PlayerProfile(
        name: 'Alex',
        roundsObserved: 4,
        averageTurnsToClose: 5.0,
        closingRiskBias: 0.2,
      );
      const b = PlayerProfile(
        name: 'Alex',
        roundsObserved: 4,
        averageTurnsToClose: 5.0,
        closingRiskBias: 0.2,
      );

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('a different field makes profiles unequal', () {
      const a = PlayerProfile(name: 'Alex', roundsObserved: 4);
      const b = PlayerProfile(name: 'Alex', roundsObserved: 5);

      expect(a, isNot(b));
    });
  });

  group('JSON serialization', () {
    test('round-trips through toJson/fromJson as Dart objects', () {
      const profile = PlayerProfile(
        name: 'Sam',
        roundsObserved: 8,
        averageTurnsToClose: 6.25,
        closingRiskBias: -0.4,
      );

      final restored = PlayerProfile.fromJson(profile.toJson());

      expect(restored, profile);
    });

    test('round-trips through real JSON text', () {
      const profile = PlayerProfile(
        name: 'Sam',
        roundsObserved: 8,
        averageTurnsToClose: 6.25,
        closingRiskBias: -0.4,
      );

      final text = jsonEncode(profile.toJson());
      final decoded =
          jsonDecode(text) as Map<String, Object?>;
      final restored = PlayerProfile.fromJson(decoded);

      expect(restored, profile);
    });

    test('accepts a whole-number average that decodes as an int', () {
      // A hand-written or alternate encoder might emit "6" instead of
      // "6.0" for a whole-number double. jsonDecode then produces a Dart
      // int, not a double, for that field.
      final decoded =
          jsonDecode(
                '{"name": "Sam", "roundsObserved": 8, '
                '"averageTurnsToClose": 6, "closingRiskBias": 0}',
              )
              as Map<String, Object?>;

      final profile = PlayerProfile.fromJson(decoded);

      expect(profile.averageTurnsToClose, 6.0);
      expect(profile.closingRiskBias, 0.0);
    });

    test('fromJson fills in defaults for missing optional keys', () {
      final profile = PlayerProfile.fromJson({'name': 'Sam'});

      expect(profile.name, 'Sam');
      expect(profile.roundsObserved, 0);
      expect(profile.averageTurnsToClose, isNull);
      expect(profile.closingRiskBias, 0.0);
    });
  });
}
