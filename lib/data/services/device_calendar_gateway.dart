import 'package:device_calendar_plus/device_calendar_plus.dart' as dcp;
import 'package:flutter/foundation.dart';

import '../../core/localization/app_strings.dart';
import '../../core/utils/error_log.dart';

class DeviceCalendarInfo {
  final String id;
  final String name;
  final String? accountName;
  final String? accountType;

  final bool isDefault;
  final bool readOnly;

  final int? color;

  const DeviceCalendarInfo({
    required this.id,
    required this.name,
    this.accountName,
    this.accountType,
    this.isDefault = false,
    this.readOnly = false,
    this.color,
  });
}

class DeviceEventInfo {
  final String id;
  final String calendarId;
  final String title;
  final String? description;
  final String? location;
  final DateTime start;

  final DateTime end;
  final bool allDay;

  final String? repeat;
  final List<int>? reminders;

  const DeviceEventInfo({
    required this.id,
    required this.calendarId,
    required this.title,
    this.description,
    this.location,
    required this.start,
    required this.end,
    this.allDay = false,
    this.repeat,
    this.reminders,
  });
}

class DeviceEventDraft {
  final String calendarId;
  final String title;
  final String? description;
  final String? location;
  final DateTime start;

  final DateTime end;
  final bool allDay;

  final String? repeat;

  final List<int>? reminders;

  const DeviceEventDraft({
    required this.calendarId,
    required this.title,
    this.description,
    this.location,
    required this.start,
    required this.end,
    this.allDay = false,
    this.repeat,
    this.reminders,
  });
}

enum DeviceUpdateResult { updated, gone, failed }

class EventRemovedByUser implements Exception {
  const EventRemovedByUser();
}

abstract class DeviceCalendarGateway {
  static DeviceCalendarGateway instance = PluginDeviceCalendarGateway();

  Future<bool> hasAccess();

  Future<bool> requestAccess();

  Future<List<DeviceCalendarInfo>?> calendars();

  Future<String?> createCalendar(String name,
      {String? colorHex, String? accountName});

  Future<List<DeviceEventInfo>?> events(
      List<String> calendarIds, DateTime from, DateTime to);

  Future<String?> createEvent(DeviceEventDraft draft);

  Future<DeviceUpdateResult> updateEvent(String eventId, DeviceEventDraft draft);

  Future<bool> deleteEvent(String eventId);

  Future<String?> saveEvent(DeviceEventDraft draft,
      {String? eventId, bool restore = true}) async {
    final id = eventId?.trim();
    if (id != null && id.isNotEmpty) {
      switch (await updateEvent(id, draft)) {
        case DeviceUpdateResult.updated:
          return id;
        case DeviceUpdateResult.failed:
          return null;
        case DeviceUpdateResult.gone:
          if (!restore) throw const EventRemovedByUser();
      }
    }
    return createEvent(draft);
  }

  @visibleForTesting
  static dcp.RecurrenceRule? ruleFor(String? repeat) => switch (repeat) {
        'daily' => const dcp.DailyRecurrence(),
        'weekly' => const dcp.WeeklyRecurrence(),
        'monthly' => dcp.MonthlyRecurrence(),
        'yearly' => dcp.YearlyRecurrence(),
        _ => null,
      };

  @visibleForTesting
  static String? repeatOf(dcp.RecurrenceRule? rule) => switch (rule) {
        dcp.DailyRecurrence() => 'daily',
        dcp.WeeklyRecurrence() => 'weekly',
        dcp.MonthlyRecurrence() => 'monthly',
        dcp.YearlyRecurrence() => 'yearly',
        _ => null,
      };
}

class PluginDeviceCalendarGateway extends DeviceCalendarGateway {
  dcp.DeviceCalendar get _p => dcp.DeviceCalendar.instance;

  static void _log(String where, Object e) => ErrorLog.note('DEVICE CALENDAR $where', e);

  static String _title(String t) =>
      t.trim().isEmpty ? tr('Подія без назви', 'Untitled event') : t.trim();

  static List<Duration>? _reminders(List<int>? minutes) => minutes == null
      ? null
      : [for (final m in minutes) if (m >= 0) Duration(minutes: m)];

  static dcp.Patch<String> _text(String? v) => (v == null || v.trim().isEmpty)
      ? const dcp.Patch<String>.clear()
      : dcp.Patch<String>.set(v);

  static DateTime _end(DeviceEventDraft d) {
    if (!d.end.isBefore(d.start)) return d.end;
    return d.allDay
        ? DateTime(d.start.year, d.start.month, d.start.day + 1)
        : d.start;
  }

  @override
  Future<bool> hasAccess() async {
    try {
      return await _p.hasPermissions() == dcp.CalendarPermissionStatus.granted;
    } catch (e) {
      _log('ACCESS', e);
      return false;
    }
  }

  @override
  Future<bool> requestAccess() async {
    try {
      return await _p.requestPermissions() ==
          dcp.CalendarPermissionStatus.granted;
    } catch (e) {
      _log('REQUEST', e);
      return false;
    }
  }

  @override
  Future<List<DeviceCalendarInfo>?> calendars() async {
    try {
      final list = await _p.listCalendars();
      return [
        for (final c in list)
          DeviceCalendarInfo(
            id: c.id,
            name: c.name,
            accountName: c.accountName,
            accountType: c.accountType,
            isDefault: c.isPrimary,
            readOnly: c.readOnly,
            color: c.color?.toARGB32(),
          ),
      ];
    } catch (e) {
      _log('LIST', e);
      return null;
    }
  }

  @override
  Future<String?> createCalendar(String name,
      {String? colorHex, String? accountName}) async {
    try {
      return await _p.createCalendar(
        name: name,
        colorHex: colorHex,
        android: accountName == null
            ? null
            : dcp.CalendarOptionsAndroid(accountName: accountName),
      );
    } catch (e) {
      _log('CREATE CALENDAR', e);
      return null;
    }
  }

  @override
  Future<List<DeviceEventInfo>?> events(
      List<String> calendarIds, DateTime from, DateTime to) async {
    if (calendarIds.isEmpty) return const [];
    try {
      final list = await _p
          .listEvents(from, to, calendarIds: calendarIds)
          .timeout(const Duration(seconds: 20));
      return [
        for (final e in list)
          DeviceEventInfo(
            id: e.eventId,
            calendarId: e.calendarId,
            title: e.title,
            description: e.description,
            location: e.location,
            start: e.startDate,
            end: e.endDate,
            allDay: e.isAllDay,
            repeat: DeviceCalendarGateway.repeatOf(e.recurrenceRule),
            reminders: e.reminders?.map((d) => d.inMinutes).toList(),
          ),
      ];
    } catch (e) {
      _log('EVENTS', e);
      return null;
    }
  }

  @override
  Future<String?> createEvent(DeviceEventDraft d) async {
    try {
      return await _p.createEvent(
        calendarId: d.calendarId,
        title: _title(d.title),
        startDate: d.start,
        endDate: _end(d),
        isAllDay: d.allDay,
        description: d.description,
        location: d.location,
        recurrenceRule: DeviceCalendarGateway.ruleFor(d.repeat),
        reminders: _reminders(d.reminders),
      );
    } catch (e) {
      _log('CREATE', e);
      return null;
    }
  }

  @override
  Future<DeviceUpdateResult> updateEvent(
      String eventId, DeviceEventDraft d) async {
    final end = _end(d);
    final reminders = _reminders(d.reminders);
    if (d.repeat == null) {
      try {
        await _p.updateEvent(
          instanceId: eventId,
          title: _title(d.title),
          startDate: d.start,
          endDate: end,
          isAllDay: d.allDay,
          description: _text(d.description),
          location: _text(d.location),
          reminders: reminders == null ? null : dcp.Patch.set(reminders),
        );
        return DeviceUpdateResult.updated;
      } on dcp.DeviceCalendarException catch (e) {
        if (e.errorCode == dcp.DeviceCalendarError.notFound) {
          return DeviceUpdateResult.gone;
        }
        if (e.errorCode != dcp.DeviceCalendarError.invalidArguments) {
          _log('UPDATE', e);
          return DeviceUpdateResult.failed;
        }
      } catch (e) {
        _log('UPDATE', e);
        return DeviceUpdateResult.failed;
      }
    }
    try {
      final rule = DeviceCalendarGateway.ruleFor(d.repeat);
      final duration = d.allDay
          ? Duration(
              days: DateTime.utc(end.year, end.month, end.day)
                  .difference(
                      DateTime.utc(d.start.year, d.start.month, d.start.day))
                  .inDays)
          : end.difference(d.start);
      await _p.updateRecurring(
        eventId,
        dcp.EventSpan.allEvents,
        title: _title(d.title),
        start: d.start,
        duration: duration,
        isAllDay: d.allDay,
        description: _text(d.description),
        location: _text(d.location),
        recurrenceRule: rule == null
            ? const dcp.Patch<dcp.RecurrenceRule>.clear()
            : dcp.Patch<dcp.RecurrenceRule>.set(rule),
        reminders: reminders == null ? null : dcp.Patch.set(reminders),
      );
      return DeviceUpdateResult.updated;
    } on dcp.DeviceCalendarException catch (e) {
      if (e.errorCode == dcp.DeviceCalendarError.notFound) {
        return DeviceUpdateResult.gone;
      }
      _log('UPDATE SERIES', e);
      return DeviceUpdateResult.failed;
    } catch (e) {
      _log('UPDATE SERIES', e);
      return DeviceUpdateResult.failed;
    }
  }

  @override
  Future<bool> deleteEvent(String eventId) async {
    if (eventId.trim().isEmpty) return false;
    try {
      await _p.deleteEvent(instanceId: eventId);
      return true;
    } on dcp.DeviceCalendarException catch (e) {
      if (e.errorCode == dcp.DeviceCalendarError.notFound) return true;
      if (e.errorCode != dcp.DeviceCalendarError.invalidArguments) {
        _log('DELETE', e);
        return false;
      }
    } catch (e) {
      _log('DELETE', e);
      return false;
    }
    try {
      await _p.deleteRecurring(eventId, dcp.EventSpan.allEvents);
      return true;
    } on dcp.DeviceCalendarException catch (e) {
      if (e.errorCode == dcp.DeviceCalendarError.notFound) return true;
      _log('DELETE SERIES', e);
      return false;
    } catch (e) {
      _log('DELETE SERIES', e);
      return false;
    }
  }
}
