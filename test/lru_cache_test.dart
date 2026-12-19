import 'package:daily_tracker_app/core/utils/lru_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the oldest entry goes when the cache is full', () {
    final c = LruCache<String, int>(2);
    c['a'] = 1;
    c['b'] = 2;
    c['c'] = 3;
    expect(c.containsKey('a'), isFalse);
    expect(c.keys, ['b', 'c']);
  });

  test('a read makes the entry the newest', () {
    final c = LruCache<String, int>(2);
    c['a'] = 1;
    c['b'] = 2;
    expect(c['a'], 1);
    c['c'] = 3;
    expect(c.keys, ['a', 'c']);
    expect(c['b'], isNull);
  });

  test('containsKey does not change the order', () {
    final c = LruCache<String, int>(2);
    c['a'] = 1;
    c['b'] = 2;
    expect(c.containsKey('a'), isTrue);
    c['c'] = 3;
    expect(c.keys, ['b', 'c']);
  });

  test('a null value is kept and found', () {
    final c = LruCache<String, int?>(2);
    c['a'] = null;
    expect(c.containsKey('a'), isTrue);
    expect(c.putIfAbsent('a', () => 5), isNull);
  });

  test('putIfAbsent makes a value once', () {
    final c = LruCache<String, int>(3);
    var made = 0;
    int make() => ++made;
    expect(c.putIfAbsent('x', make), 1);
    expect(c.putIfAbsent('x', make), 1);
    expect(made, 1);
  });

  test('overwrite, remove and clear', () {
    final c = LruCache<String, int>(2);
    c['a'] = 1;
    c['b'] = 2;
    c['a'] = 10;
    expect(c.keys, ['b', 'a']);
    expect(c.length, 2);
    expect(c.remove('b'), 2);
    expect(c.length, 1);
    c.clear();
    expect(c.isEmpty, isTrue);
  });
}
