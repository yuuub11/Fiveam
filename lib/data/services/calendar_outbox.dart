import 'dart:convert';

import '../../core/utils/error_log.dart';
import '../../core/utils/logical_date_helper.dart';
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

  final Set<String> _restores = {};

  final Map<String, String> _removed = {};

  List<String> get writes => _writes.keys.toList();
  Map<String, PendingEventDelete> get deletes => Map.of(_deletes);

  bool hasWrite(String slotId) => _writes.containsKey(slotId);
  bool hasDelete(String eventId) => _deletes.containsKey(eventId);
  bool restores(String slotId) => _restores.contains(slotId);
  bool isRemoved(String slotId) => _removed.containsKey(slotId);

  Future<void> _saving = Future.value();

  Future<void> load({DateTime? now}) async {
    await _saving;
    _writes.clear();
    _deletes.clear();
    _restores.clear();
    _removed.clear();
    final oldest =
        (now ?? DateTime.now()).subtract(const Duration(days: keepDays));
    final from = oldest.millisecondsSinceEpoch;
    try {
      final m = jsonDecode(await RecordStore.readText(key) ?? '{}');
      if (m is! Map) return;
      if (m['writes'] case final Map w) {
        w.forEach((id, at) {
          if (at is int && at >= from) _writes['$id'] = at;
        });
      }
      if (m['restores'] case final List r) {
        _restores.addAll(r.whereType<String>().where(_writes.containsKey));
      }
      if (m['removed'] case final Map r) {
        final day = LogicalDateHelper.formatKey(oldest);
        r.forEach((id, on) {
          if (on is String && on.compareTo(day) >= 0) _removed['$id'] = on;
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

  void addWrite(String slotId, {bool retry = false, bool restore = false}) {
    if (restore) _restores.add(slotId);
    _deletes.removeWhere((_, d) => d.slotId == slotId);
    final first = _writes.remove(slotId);
    _writes[slotId] = (retry ? first : null) ?? _now();
    _save();
  }

  void addDelete(String eventId,
      {required String slotId, required String day, bool retry = false}) {
    _writes.remove(slotId);
    _restores.remove(slotId);
    _removed.remove(slotId);
    final first = _deletes.remove(eventId)?.at;
    _deletes[eventId] =
        (slotId: slotId, day: day, at: (retry ? first : null) ?? _now());
    _save();
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  void doneWrite(String slotId) {
    _restores.remove(slotId);
    if (_writes.remove(slotId) != null) _save();
  }

  void markRemoved(String slotId, String day) {
    if (_removed[slotId] == day) return;
    _removed[slotId] = day;
    _save();
  }

  void clearRemoved(String slotId) {
    if (_removed.remove(slotId) != null) _save();
  }

  void doneDelete(String eventId) {
    if (_deletes.remove(eventId) != null) _save();
  }

  void clear() {
    if (_writes.isEmpty && _deletes.isEmpty && _removed.isEmpty) return;
    _writes.clear();
    _deletes.clear();
    _restores.clear();
    _removed.clear();
    _save();
  }

  /// Done when every change so far is stored.
  Future<void> get saved => _saving;

  void _save() {
    _saving = _saving.then((_) async {
      try {
        await RecordStore.writeText(
          key,
          _writes.isEmpty && _deletes.isEmpty && _removed.isEmpty
              ? null
              : jsonEncode({
                  'writes': _writes,
                  'restores': [..._restores],
                  'removed': _removed,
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
