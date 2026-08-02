import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

void main() {
  group('reference deck composition', () {
    test('contains 150 cards', () {
      expect(referenceDeckSize, 150);
    });

    test('covers exactly the values -2 through 12', () {
      expect(
        kReferenceDeckComposition.keys.toList()..sort(),
        [for (var v = -2; v <= 12; v++) v],
      );
    });

    test('has the documented counts for the irregular values', () {
      expect(kReferenceDeckComposition[-2], 5);
      expect(kReferenceDeckComposition[-1], 10);
      expect(kReferenceDeckComposition[0], 15);
    });

    test('has 10 copies of each value from 1 to 12', () {
      for (var v = 1; v <= 12; v++) {
        expect(kReferenceDeckComposition[v], 10, reason: 'value $v');
      }
    });
  });
}
