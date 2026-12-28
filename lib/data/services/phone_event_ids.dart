import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/utils/error_log.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/schedule_slot.dart';
import '../db/record_store.dart';
import 'device_calendar_gateway.dart';
import 'secret_store.dart';

/// Which event of this phone's calendar belongs to a plan item. The number
/// synced with the item can come from another phone, where it means another
/// event.
class PhoneEventIds {
  PhoneEventIds._();
  static final PhoneEventIds shared = PhoneEventIds._();

  static const key = 'phone_event_ids_v1';
  static const _phoneKey = '#phone';

  @visibleForTesting
  static Future<String?> Function() phoneId = _installId;
  static Future<String?> _installId() async =>
      kIsWeb || defaultTargetPlatform != TargetPlatform.android
          ? null
          : SecretStore.deviceId(() =>
              'd${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}');

  /// An older item is found by its look (see [find]).
  static const _keepDays = 90;

  Map<String, (String, String)>? _ids; // plan item id -> (event id, day)

  Future<Map<String, (String, String)>> _load() async =>
      _ids ??= await _read() ?? {};

  static Future<Map<String, (String, String)>?> _read() async {
    final raw = await RecordStore.readText(key);
    if (raw == null) return null;
    final out = <String, (String, String)>{};
    try {
      if (jsonDecode(raw) case final Map m) {
        final from = m[_phoneKey], here = await phoneId();
        if (from is String && here != null && from != here) return out;
        m.forEach((id, v) {
          if (v case [final String event, final String day]) {
            out['$id'] = (event, day);
          }
        });
      }
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
    return out;
  }

  /// The first start with this list: the items here were written by this
  /// phone. Later ones can come from another phone.
  Future<void> seed(Iterable<ScheduleSlotItem> slots) async {
    if (_ids != null) return;
    final saved = await _read();
    if (saved != null) {
      _ids = saved;
      return;
    }
    _ids = {
      for (final s in slots)
        if (isPhoneId(s.calendarEventId))
          s.id: (s.calendarEventId!.trim(), s.logicalDate),
    };
    await _save();
  }

  static bool isPhoneId(String? id) =>
      id != null && RegExp(r'^\d+$').hasMatch(id.trim());

  Future<void> put(String slotId, String eventId, String day) async {
    final ids = await _load();
    if (ids[slotId] == (eventId, day)) return;
    ids[slotId] = (eventId, day);
    await _save();
  }

  Future<void> remove(String slotId) async {
    if ((await _load()).remove(slotId) != null) await _save();
  }

  Future<void> clear() async {
    _ids = {};
    await _save();
  }

  void forgetForTest() => _ids = null;

  static bool _madeByApp(DeviceEventInfo e) =>
      RegExp(r'Fiveam (Google )?Calendar Sync').hasMatch(e.description ?? '');

  Future<({bool ok, String? id})> findMade(
    DeviceCalendarGateway gateway, {
    required String slotId,
    required String saved,
  }) async {
    final own = (await _load())[slotId]?.$1;
    final id = own ?? saved;
    if (own == null && _ids!.values.any((v) => v.$1 == saved)) {
      return (ok: true, id: null);
    }
    final calendars = await gateway.calendars();
    if (calendars == null) return (ok: false, id: null);
    final today = LogicalDateHelper.currentLogicalDate();
    final list = await gateway.events(
      [for (final c in calendars) if (!c.readOnly) c.id],
      LogicalDateHelper.addDays(today, -400),
      LogicalDateHelper.addDays(today, 32),
    );
    if (list == null) return (ok: false, id: null);
    final made = list.any((e) => e.id == id && _madeByApp(e));
    return (ok: true, id: made ? id : null);
  }

  Future<void> _save() async {
    final from = LogicalDateHelper.formatKey(LogicalDateHelper.addDays(
        LogicalDateHelper.currentLogicalDate(), -_keepDays));
    _ids!.removeWhere((_, v) => v.$2.compareTo(from) < 0);
    final phone = _ids!.isEmpty ? null : await phoneId();
    await RecordStore.writeText(
        key,
        jsonEncode({
          _phoneKey: ?phone,
          for (final e in _ids!.entries) e.key: [e.value.$1, e.value.$2],
        }));
  }

  /// The event of [slotId] on this phone. [synced]: the number that came with
  /// the item; it counts only when that event is made by Fiveam and has the
  /// title or the start of the item (a new install knows no numbers).
  /// `ok: false`: the calendar cannot be read now.
  Future<({bool ok, String? id})> find(
    DeviceCalendarGateway gateway, {
    required String slotId,
    required String day,
    String? synced,
    String? title,
    DateTime? start,
  }) async {
    final own = (await _load())[slotId]?.$1;
    if (own != null) return (ok: true, id: own);
    // No number, or the event of another item here.
    if (!isPhoneId(synced) || _ids!.values.any((v) => v.$1 == synced!.trim())) {
      return (ok: true, id: null);
    }
    final d = DateTime.tryParse(day);
    final calendars = await gateway.calendars();
    if (d == null) return (ok: true, id: null);
    if (calendars == null) return (ok: false, id: null);
    final list = await gateway.events(
      [for (final c in calendars) if (!c.readOnly) c.id],
      LogicalDateHelper.addDays(d, -31),
      LogicalDateHelper.addDays(d, 32),
    );
    if (list == null) return (ok: false, id: null);
    for (final e in list) {
      if (e.id != synced!.trim()) continue;
      final made = _madeByApp(e);
      final same = title != null && e.title.trim() == title.trim() ||
          (start != null
              ? e.start.isAtSameMomentAs(start)
              : LogicalDateHelper.formatKey(
                      LogicalDateHelper.getLogicalDate(e.start.toLocal())) ==
                  day);
      return (ok: true, id: made && same ? e.id : null);
    }
    return (ok: true, id: null);
  }
}
