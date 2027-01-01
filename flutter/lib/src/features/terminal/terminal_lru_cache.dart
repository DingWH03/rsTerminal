import 'dart:collection';

/// Small weight-bounded LRU cache used for textual layout caches.
///
/// Entries whose single weight exceeds [maxWeight] are not cached. Touching via
/// [get] refreshes recency; eviction drops the least-recently-used entry first.
class WeightedLruCache<K, V> {
  WeightedLruCache({
    required this.maxWeight,
    required this.maxEntries,
    required this.weightOf,
  });

  final int maxWeight;
  final int maxEntries;
  final int Function(K key, V value) weightOf;
  final LinkedHashMap<K, V> _entries = LinkedHashMap<K, V>();
  final Map<K, int> _weights = <K, int>{};
  int _totalWeight = 0;

  int get totalWeight => _totalWeight;
  int get length => _entries.length;

  V? get(K key) {
    final value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value;
    return value;
  }

  void put(K key, V value) {
    final weight = weightOf(key, value);
    if (weight > maxWeight) return;
    final oldWeight = _weights.remove(key);
    if (oldWeight != null) {
      _entries.remove(key);
      _totalWeight -= oldWeight;
    }
    _entries[key] = value;
    _weights[key] = weight;
    _totalWeight += weight;
    _evict();
  }

  void clear() {
    _entries.clear();
    _weights.clear();
    _totalWeight = 0;
  }

  void _evict() {
    while (_entries.isNotEmpty &&
        (_totalWeight > maxWeight || _entries.length > maxEntries)) {
      final oldest = _entries.keys.first;
      _entries.remove(oldest);
      final weight = _weights.remove(oldest) ?? 0;
      _totalWeight -= weight;
    }
  }
}
