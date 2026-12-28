import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'error_log.dart';

class ServerClock {
  ServerClock._();

  static const prefsKey = 'server_clock_offset_ms_v1';

  static const maxRoundTrip = Duration(seconds: 5);

  static const maxOffset = Duration(days: 2);

  static const minChange = Duration(seconds: 1);

  static Duration _offset = Duration.zero;
  static Duration? _bestRoundTrip;
  static int _rejectedInRow = 0;

  static Duration get offset => _offset;

  static DateTime now() => DateTime.now().add(_offset);

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final ms = p.getInt(prefsKey);
      if (ms != null && ms.abs() <= maxOffset.inMilliseconds) {
        _offset = Duration(milliseconds: ms);
      }
    } catch (e) {
      ErrorLog.note('SERVER CLOCK: load', e);
    }
  }

  static Future<bool> observe({
    required DateTime serverTime,
    required DateTime sentAt,
    required DateTime receivedAt,
  }) async {
    final trip = receivedAt.difference(sentAt);
    if (trip.isNegative || trip > maxRoundTrip) return false;
    final best = _bestRoundTrip;
    if (best != null && trip > best * 2) {
      if (++_rejectedInRow < 20) return false;
      _bestRoundTrip = null;
    }
    _rejectedInRow = 0;
    final middle = sentAt.add(trip ~/ 2);
    final next = serverTime.toUtc().difference(middle.toUtc());
    if (next.abs() > maxOffset) return false;
    final kept = _bestRoundTrip;
    const floorTrip = Duration(milliseconds: 50);
    final sample = trip < floorTrip ? floorTrip : trip;
    if (kept == null || sample <= kept) _bestRoundTrip = sample;
    if ((next - _offset).abs() < minChange) return false;
    _offset = next;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(prefsKey, next.inMilliseconds);
    } catch (e) {
      ErrorLog.note('SERVER CLOCK: save', e);
    }
    return true;
  }

  @visibleForTesting
  static void resetForTest([Duration offset = Duration.zero]) {
    _offset = offset;
    _bestRoundTrip = null;
    _rejectedInRow = 0;
  }
}
