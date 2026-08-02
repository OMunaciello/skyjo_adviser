import 'package:skyjo_engine/skyjo_engine.dart';
import 'package:test/test.dart';

void main() {
  group('CardMultiset', () {
    test('tally counts occurrences per value', () {
      final multiset = CardMultiset.tally([5, 5, -2, 0, 5]);

      expect(multiset.countOf(5), 3);
      expect(multiset.countOf(-2), 1);
      expect(multiset.countOf(0), 1);
      expect(multiset.countOf(7), 0);
      expect(multiset.total, 5);
    });

    test('drops zero and negative counts from distinctValues', () {
      final multiset = CardMultiset({1: 3, 2: 0, 3: -1});

      expect(multiset.distinctValues.toList(), [1]);
      expect(multiset.total, 3);
    });

    test('toFlatList expands each value by its count', () {
      final multiset = CardMultiset({4: 2, -1: 1});
      final flat = multiset.toFlatList()..sort();

      expect(flat, [-1, 4, 4]);
    });

    test('equal multisets compare equal regardless of construction path', () {
      final fromTally = CardMultiset.tally([1, 1, 2]);
      final fromMap = CardMultiset({1: 2, 2: 1});

      expect(fromTally, fromMap);
      expect(fromTally.hashCode, fromMap.hashCode);
    });
  });
}
