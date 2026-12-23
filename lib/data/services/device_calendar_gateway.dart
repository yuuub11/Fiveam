import 'package:device_calendar_plus/device_calendar_plus.dart' as dcp;
import 'package:flutter/foundation.dart';

import '../../core/localization/app_strings.dart';
import '../../core/utils/error_log.dart';

/// One calendar on the phone.
class DeviceCalendarInfo {
  final String id;
  final String name;
  final String? accountName;
  final String? accountType;

  /// The main calendar of its account (Android IS_PRIMARY).
  final bool isDefault;
  final bool readOnly;

  /// ARGB colour, or null.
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

/// One event read from the phone calendar.
class DeviceEventInfo {
  /// The event id (the same for every occurrence of a series).
  final String id;
  final String calendarId;
  final String title;
  final String? description;
  final String? location;
  final DateTime start;

  /// For an all-day event: the day after the last day (exclusive).
  final DateTime end;
  final bool allDay;

  /// 'daily' / 'weekly' / 'monthly' / 'yearly', or null.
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

/// The data of an event to write.
class DeviceEventDraft {
  final String calendarId;
  final String title;
  final String? description;
  final String? location;
  final DateTime start;

  /// For an all-day event: the day after the last day (exclusive).
  final DateTime end;
  final bool allDay;

  /// 'daily' / 'weekly' / 'monthly' / 'yearly', or null.
  final String? repeat;

  /// Minutes before the start; null keeps the calendar default.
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

/// Access to the phone calendar. The app uses only this class, so the
/// calendar package can change without changes in the services. Tests set
/// [instance] to a fake.
abstract class DeviceCalendarGateway {
  static DeviceCalendarGateway instance = PluginDeviceCalendarGateway();

  /// True when the app can read and write the calendars. No dialog.
  Future<bool> hasAccess();

  /// Shows the system dialog when needed. True when access is granted.
  Future<bool> requestAccess();

  /// All calendars, or null when the list cannot be read.
  Future<List<DeviceCalendarInfo>?> calendars();

  /// Makes a calendar. Returns its id, or null.
  Future<String?> createCalendar(String name,
      {String? colorHex, String? accountName});

  /// Events of [calendarIds] between [from] and [to], or null on error.
  Future<List<DeviceEventInfo>?> events(
      List<String> calendarIds, DateTime from, DateTime to);

  /// Makes an event. Returns its id, or null.
  Future<String?> createEvent(DeviceEventDraft draft);

  /// Changes the event [eventId] (the whole series for a repeating event).
  /// [DeviceUpdateResult.gone]: the event is not on the phone any more.
  Future<DeviceUpdateResult> updateEvent(String eventId, DeviceEventDraft draft);

  /// Deletes the event [eventId] (the whole series for a repeating event).
  /// True also when the event was already gone.
  Future<bool> deleteEvent(String eventId);

  /// Updates [eventId], or makes a new event when it is null or was deleted by
  /// the user. Null on another failure: a second event would be a duplicate.
  Future<String?> saveEvent(DeviceEventDraft draft, {String? eventId}) async {
    final id = eventId?.trim();
    if (id != null && id.isNotEmpty) {
      switch (await updateEvent(id, draft)) {
        case DeviceUpdateResult.updated:
          return id;
        case DeviceUpdateResult.failed:
          return null;
        case DeviceUpdateResult.gone:
          break;
      }
    }
    return createEvent(draft);
  }

  /// The package rule for [repeat], or null.
  @visibleForTesting
  static dcp.RecurrenceRule? ruleFor(String? repeat) => switch (repeat) {
        'daily' => const dcp.DailyRecurrence(),
        'weekly' => const dcp.WeeklyRecurrence(),
        'monthly' => dcp.MonthlyRecurrence(),
        'yearly' => dcp.YearlyRecurrence(),
        _ => null,
      };

  /// [repeat] text for a package rule, or null.
  @visibleForTesting
  static String? repeatOf(dcp.RecurrenceRule? rule) => switch (rule) {
        dcp.DailyRecurrence() => 'daily',
        dcp.WeeklyRecurrence() => 'weekly',
        dcp.MonthlyRecurrence() => 'monthly',
        dcp.YearlyRecurrence() => 'yearly',
        _ => null,
      };
}

/// [DeviceCalendarGateway] on `device_calendar_plus` (Android and iOS).
class PluginDeviceCalendarGateway extends DeviceCalendarGateway {
  dcp.DeviceCalendar get _p => dcp.DeviceCalendar.instance;

  static void _log(String where, Object e) => ErrorLog.note('DEVICE CALENDAR $where', e);

  /// The package refuses an empty title.
  static String _title(String t) =>
      t.trim().isEmpty ? tr('Подія без назви', 'Untitled event') : t.trim();

  static List<Duration>? _reminders(List<int>? minutes) => minutes == null
      ? null
      : [for (final m in minutes) if (m >= 0) Duration(minutes: m)];

  static dcp.Patch<String> _text(String? v) => (v == null || v.trim().isEmpty)
      ? const dcp.Patch<String>.clear()
      : dcp.Patch<String>.set(v);

  /// The end must not be before the start (the package throws).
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
      // A phone calendar provider can hang: a limit, as for Google.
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
    // A one-off event: a plain update. A series (or a one-off that gets a
    // repeat) needs the series call; the package refuses a series in the
    // plain update with invalidArguments.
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
      // All-day: whole days (a daylight-saving day has 23 or 25 hours).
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
    // A bare id of a series: delete the whole series.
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
