import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/terminal/terminal_lru_cache.dart';

void main() {
  test('weighted LRU evicts least-recently-used and oversized entries', () {
    final cache = WeightedLruCache<String, int>(
      maxWeight: 100,
      maxEntries: 3,
      weightOf: (_, value) => value,
    );
    cache.put('a', 40);
    cache.put('b', 40);
    expect(cache.totalWeight, 80);
    expect(cache.get('a'), 40);
    cache.put('c', 30);
    // b is oldest after touching a; adding c exceeds 100 and evicts b.
    expect(cache.get('b'), isNull);
    expect(cache.get('a'), 40);
    expect(cache.get('c'), 30);
    expect(cache.totalWeight, 70);
    // Entry-count cap also applies.
    cache.put('d', 10);
    cache.put('e', 10);
    expect(cache.length, lessThanOrEqualTo(3));
    expect(cache.totalWeight, lessThanOrEqualTo(100));
    // A single oversized entry is skipped rather than breaking the budget.
    cache.put('huge', 500);
    expect(cache.get('huge'), isNull);
    expect(cache.totalWeight, lessThanOrEqualTo(100));
    cache.clear();
    expect(cache.length, 0);
    expect(cache.totalWeight, 0);
  });
  test('weighted LRU notifies evicted and cleared values', () {
    final disposed = <String>[];
    final cache = WeightedLruCache<String, String>(
      maxWeight: 100,
      maxEntries: 2,
      weightOf: (_, value) => value == 'H' ? 500 : 40,
      onEvict: disposed.add,
    );
    cache.put('a', 'A');
    cache.put('b', 'B');
    cache.put('c', 'C');
    expect(disposed, ['A']);
    cache.put('b', 'B2');
    expect(disposed, ['A', 'B']);
    cache.put('huge', 'H');
    expect(disposed, ['A', 'B', 'H']);
    cache.clear();
    expect(disposed, ['A', 'B', 'H', 'C', 'B2']);
  });
}
