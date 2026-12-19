/// A map that keeps at most [capacity] entries. Each read or write makes
/// an entry the newest; when the cache is full, the oldest entry goes.
class LruCache<K, V> {
  LruCache(this.capacity)
      : assert(capacity > 0, 'capacity must be at least 1');

  final int capacity;

  // A Dart map keeps insertion order: the first key is the oldest.
  final Map<K, V> _map = {};

  int get length => _map.length;
  bool get isEmpty => _map.isEmpty;

  /// The keys from the oldest to the newest.
  Iterable<K> get keys => _map.keys;

  /// True when [key] is in the cache. Does not make the entry newer.
  bool containsKey(K key) => _map.containsKey(key);

  /// The value of [key] (it becomes the newest), or null.
  V? operator [](K key) {
    if (!_map.containsKey(key)) return null;
    final value = _map.remove(key) as V;
    _map[key] = value;
    return value;
  }

  /// Stores [value] as the newest entry and drops the oldest ones over
  /// [capacity].
  void operator []=(K key, V value) {
    _map.remove(key);
    _map[key] = value;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
  }

  /// The value of [key]; when it is missing, [make] makes and stores it.
  V putIfAbsent(K key, V Function() make) {
    if (_map.containsKey(key)) return this[key] as V;
    final value = make();
    this[key] = value;
    return value;
  }

  V? remove(K key) => _map.remove(key);

  void clear() => _map.clear();
}
