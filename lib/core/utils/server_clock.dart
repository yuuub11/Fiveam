import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'error_log.dart';

/// The server's time, as seen from this device. Sync compares change times of
/// different devices, so all of them must use one clock: each cloud write
/// returns the server time, and the offset is kept.
class ServerClock {
  ServerClock._();

  static const prefsKey = 'server_clock_offset_ms_v1';

  /// Answers slower than this give a time too uncertain to use.
  static const maxRoundTrip = Duration(seconds: 5);

  /// Larger offsets are treated as a bad answer, not a wrong clock.
  static const maxOffset = Duration(days: 2);

  /// Smaller changes of the offset are ignored.
  static const minChange = Duration(seconds: 1);

  static Duration _offset = Duration.zero;
  static Duration? _bestRoundTrip;
  static int _rejectedInRow = 0;

  /// Server time minus device time (server = device + offset).
  static Duration get offset => _offset;

  /// The current time on the server's clock (local time zone).
  static DateTime now() => DateTime.now().add(_offset);

  /// Reads the saved offset (app start).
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

  /// One cloud write (device times [sentAt], [receivedAt]) with its
  /// [serverTime]. Only a short round trip gives a good estimate. True when
  /// the offset changed.
  static Future<bool> observe({
    required DateTime serverTime,
    required DateTime sentAt,
    required DateTime receivedAt,
  }) async {
    final trip = receivedAt.difference(sentAt);
    if (trip.isNegative || trip > maxRoundTrip) return false;
    final best = _bestRoundTrip;
    if (best != null && trip > best * 2) {
      // The network changed (Wi-Fi to mobile data): after many slow samples
      // the old best no longer applies, or the clock stops correcting.
      if (++_rejectedInRow < 20) return false;
      _bestRoundTrip = null;
    }
    _rejectedInRow = 0;
    final middle = sentAt.add(trip ~/ 2);
    final next = serverTime.toUtc().difference(middle.toUtc());
    if (next.abs() > maxOffset) return false;
    final kept = _bestRoundTrip;
    // Floor at 50ms so a zero/sub-ms local trip cannot lock out future samples.
    const floorTrip = Duration(milliseconds: 50);
    final sample = trip < floorTrip ? floorTrip : trip;
    if (kept == null || sample <= kept) _bestRoundTrip = sample;
    // Under a second is network noise, not a wrong clock: keep the offset
    // steady (and do not write prefs on every upload).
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
