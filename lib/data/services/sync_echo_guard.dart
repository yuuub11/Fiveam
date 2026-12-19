import '../../core/utils/clock_age.dart';
import 'sync_codec.dart';

/// Realtime sends every write back to its author. Remembers the last minute of
/// own writes, so an old echo cannot undo a newer change.
class SyncEchoGuard {
  static const window = Duration(seconds: 60);

  // Payloads sent in the last [window], by record key.
  final Map<String, List<(String, DateTime)>> _pushes = {};

  // Deletes made here in the last [window], by record key.
  final Map<String, DateTime> _deletes = {};

  DateTime _lastSweep = DateTime.now();

  int get entries => _pushes.length + _deletes.length;

  /// Drops entries older than [window] for every key, at most once a
  /// window: after a first full sync each record had an entry kept for the
  /// whole run (5-10 MB).
  void sweep(DateTime now, {bool force = false}) {
    if (force) _lastSweep = DateTime(2000);
    if (!olderThan(_lastSweep, window, now: now)) return;
    _lastSweep = now;
    _pushes.removeWhere((_, list) {
      list.removeWhere((e) => olderThan(e.$2, window, now: now));
      return list.isEmpty;
    });
    _deletes.removeWhere((_, at) => olderThan(at, window, now: now));
  }

  /// [data] was just sent for [key].
  void rememberPush(String key, Map<String, dynamic> data, {String? text}) {
    final now = DateTime.now();
    sweep(now);
    final list = _pushes.putIfAbsent(key, () => []);
    list.removeWhere((e) => olderThan(e.$2, window, now: now));
    // [text] lets the caller encode the record once for hash and echo.
    list.add((text ?? SyncCodec.canonicalText(data), now));
  }

  /// [key] was just deleted here.
  void rememberDelete(String key) {
    final now = DateTime.now();
    sweep(now);
    _deletes[key] = now;
  }

  bool isOwnDelete(String key) {
    final at = _deletes[key];
    if (at == null) return false;
    if (olderThan(at, window)) {
      _deletes.remove(key);
      return false;
    }
    return true;
  }

  bool isOwnPush(String key, Map<String, dynamic> data) {
    final list = _pushes[key];
    if (list == null) return false;
    final now = DateTime.now();
    list.removeWhere((e) => olderThan(e.$2, window, now: now));
    if (list.isEmpty) {
      _pushes.remove(key);
      return false;
    }
    final s = SyncCodec.canonicalText(data);
    return list.any((e) => e.$1 == s);
  }

  void clear() {
    _pushes.clear();
    _deletes.clear();
  }
}
