import 'dart:convert';

import '../../core/utils/error_log.dart';
import '../db/record_store.dart';

/// A calendar event to delete: the plan item it was made from and its day.
typedef PendingEventDelete = ({String slotId, String day, int at});

/// Calendar changes of plan items that are not in the calendar yet. Stored,
/// so a change made offline is sent after a restart too.
class CalendarOutbox {
  /// The queue of the app; tests may make their own.
  static final shared = CalendarOutbox();

  static const key = 'calendar_outbox_v1';

  /// A change that failed this long is dropped (no access, another account).
  static const keepDays = 30;

  final Map<String, int> _writes = {}; // plan item id -> queued at (ms)
  final Map<String, PendingEventDelete> _deletes = {}; // by event id

  List<String> get writes => _writes.keys.toList();
  Map<String, PendingEventDelete> get deletes => Map.of(_deletes);

  bool hasWrite(String slotId) => _writes.containsKey(slotId);
  bool hasDelete(String eventId) => _deletes.containsKey(eventId);

  Future<void> _saving = Future.value();

  Future<void> load({DateTime? now}) async {
    await _saving;
    _writes.clear();
    _deletes.clear();
    final from = (now ?? DateTime.now())
        .subtract(const Duration(days: keepDays))
        .millisecondsSinceEpoch;
    try {
      final m = jsonDecode(await RecordStore.readText(key) ?? '{}');
      if (m is! Map) return;
      if (m['writes'] case final Map w) {
        w.forEach((id, at) {
          if (at is int && at >= from) _writes['$id'] = at;
        });
      }
      if (m['deletes'] case final Map d) {
        d.forEach((event, v) {
          if (v case {'slot': final String slot, 'day': final String day, 'at': final int at}
              when at >= from) {
            _deletes['$event'] = (slotId: slot, day: day, at: at);
          }
        });
      }
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
  }

  /// The item is there again or changed: its event must not be deleted.
  /// [retry]: the same change is sent again. It keeps its first time, so one
  /// that always fails is dropped after [keepDays], and goes to the end, so
  /// it does not hold the others.
  void addWrite(String slotId, {bool retry = false}) {
    _deletes.removeWhere((_, d) => d.slotId == slotId);
    final first = _writes.remove(slotId);
    _writes[slotId] = (retry ? first : null) ?? _now();
    _save();
  }

  void addDelete(String eventId,
      {required String slotId, required String day, bool retry = false}) {
    _writes.remove(slotId);
    final first = _deletes.remove(eventId)?.at;
    _deletes[eventId] =
        (slotId: slotId, day: day, at: (retry ? first : null) ?? _now());
    _save();
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  void doneWrite(String slotId) {
    if (_writes.remove(slotId) != null) _save();
  }

  void doneDelete(String eventId) {
    if (_deletes.remove(eventId) != null) _save();
  }

  void clear() {
    if (_writes.isEmpty && _deletes.isEmpty) return;
    _writes.clear();
    _deletes.clear();
    _save();
  }

  /// Done when every change so far is stored.
  Future<void> get saved => _saving;

  void _save() {
    _saving = _saving.then((_) async {
      try {
        await RecordStore.writeText(
          key,
          _writes.isEmpty && _deletes.isEmpty
              ? null
              : jsonEncode({
                  'writes': _writes,
                  'deletes': {
                    for (final e in _deletes.entries)
                      e.key: {
                        'slot': e.value.slotId,
                        'day': e.value.day,
                        'at': e.value.at,
                      },
                  },
                }),
        );
      } catch (e, st) {
        ErrorLog.record(e, st);
      }
    });
  }
}
