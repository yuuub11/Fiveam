class LruCache<K, V> {
  LruCache(this.capacity)
      : assert(capacity > 0, 'capacity must be at least 1');

  final int capacity;

  final Map<K, V> _map = {};

  int get length => _map.length;
  bool get isEmpty => _map.isEmpty;

  Iterable<K> get keys => _map.keys;

  bool containsKey(K key) => _map.containsKey(key);

  V? operator [](K key) {
    if (!_map.containsKey(key)) return null;
    final value = _map.remove(key) as V;
    _map[key] = value;
    return value;
  }

  void operator []=(K key, V value) {
    _map.remove(key);
    _map[key] = value;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
  }

  V putIfAbsent(K key, V Function() make) {
    if (_map.containsKey(key)) return this[key] as V;
    final value = make();
    this[key] = value;
    return value;
  }

  V? remove(K key) => _map.remove(key);

  void clear() => _map.clear();
}
