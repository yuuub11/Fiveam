import 'dart:io';

import 'package:flutter/foundation.dart';

import 'device_calendar_gateway.dart';
import 'settings_service.dart';

/// The phone calendar part of calendar sync: access and the choice of the
/// calendar to write to. Events are written through
/// [DeviceCalendarGateway].
class PhoneCalendarService {
  static final PhoneCalendarService _instance = PhoneCalendarService._internal();
  factory PhoneCalendarService() => _instance;
  PhoneCalendarService._internal();

  DeviceCalendarGateway get gateway => DeviceCalendarGateway.instance;

  /// Tests: true makes [supported] true on any platform (with a fake
  /// gateway).
  @visibleForTesting
  static bool supportedForTest = false;

  /// The phone calendar exists only on Android and iOS.
  static bool get supported =>
      supportedForTest || (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  /// True when the app may read and write the phone calendars. Asks the
  /// user (system dialog) when access was not given yet.
  Future<bool> hasCalendarPermissions() async {
    if (!supported) return true;
    try {
      if (await gateway.hasAccess()) return true;
      final granted = await gateway.requestAccess();
      // The calendar provider needs a moment after a fresh grant.
      if (granted) await Future.delayed(const Duration(milliseconds: 300));
      return granted;
    } catch (e) {
      debugPrint('[PHONE CALENDAR PERMISSIONS ERROR] $e');
      return false;
    }
  }

  /// All calendars; one retry after a short wait (the provider can answer
  /// empty right after a grant). Null when there are none.
  Future<List<DeviceCalendarInfo>?> _calendars() async {
    var list = await gateway.calendars();
    if (list == null || list.isEmpty) {
      await Future.delayed(const Duration(milliseconds: 350));
      list = await gateway.calendars();
    }
    return (list == null || list.isEmpty) ? null : list;
  }

  static bool isHolidayOrFeedCalendar(DeviceCalendarInfo c) {
    final name = c.name.toLowerCase();
    final accName = (c.accountName ?? '').toLowerCase();
    final accType = (c.accountType ?? '').toLowerCase();

    if (name.contains('holiday') ||
        name.contains('свята') ||
        name.contains('праздник')) {
      return true;
    }
    if (name.contains('birthday') ||
        name.contains('народжен') ||
        name.contains('рождени')) {
      return true;
    }
    if (name.contains('contact') || name.contains('контакт')) return true;
    if (name.contains('weather') || name.contains('погода')) return true;
    if (accName.contains('holiday') || accName.contains('birthday')) {
      return true;
    }
    if (accType.contains('holiday')) return true;
    return false;
  }

  /// Samsung account types by their package names ("com.osp.app.signin",
  /// "com.sec.android...", "com.samsung..."). A plain "sec" or "osp" inside
  /// any other name (for example "secure") is not Samsung.
  static bool isSamsungAccountType(String accType) {
    final t = accType.toLowerCase();
    return t.contains('samsung') ||
        t.contains('knox') ||
        t.startsWith('com.sec.') ||
        t.startsWith('com.osp.');
  }

  /// A Samsung calendar (also when its name is a Gmail address).
  static bool isSamsungCalendar(DeviceCalendarInfo c) {
    final accType = (c.accountType ?? '').toLowerCase();
    final accName = (c.accountName ?? '').toLowerCase();
    final name = c.name.toLowerCase();
    return isSamsungAccountType(accType) ||
        name.contains('samsung') ||
        name.contains('мій календар') ||
        name.contains('мой календар') ||
        name.contains('my calendar') ||
        accName.contains('samsung');
  }

  /// A calendar of a Google account (never a Samsung one).
  static bool isGoogleCalendar(DeviceCalendarInfo c) {
    if (isSamsungCalendar(c)) return false;
    final accType = (c.accountType ?? '').toLowerCase();
    final accName = (c.accountName ?? '').toLowerCase();
    return accType == 'com.google' ||
        accType.contains('google') ||
        accName.endsWith('@gmail.com');
  }

  /// The local phone / Samsung calendar (no account needed).
  Future<DeviceCalendarInfo?> findDeviceSystemCalendar() async {
    if (!supported) return null;
    try {
      if (!await hasCalendarPermissions()) return null;
      final all = await _calendars();
      if (all == null) return null;
      final pool = all.where((c) => !isHolidayOrFeedCalendar(c)).toList();
      final candidates = pool.isNotEmpty ? pool : all;

      bool isGoogle(DeviceCalendarInfo c) {
        final accType = (c.accountType ?? '').toLowerCase();
        final accName = (c.accountName ?? '').toLowerCase();
        return accType.contains('google') || accName.endsWith('@gmail.com');
      }

      // 1. The calendar the user chose before (only when already in device mode and non-Google).
      final curSettings = SettingsService().cachedSettings;
      final savedCalId = curSettings.selectedCalendarId;
      if (curSettings.calendarSyncTarget == 'device' &&
          savedCalId != null &&
          savedCalId.isNotEmpty &&
          savedCalId != 'primary') {
        for (final c in candidates) {
          if (c.id == savedCalId && !c.readOnly && !isGoogle(c)) return c;
        }
      }

      // 2. A writable calendar that is not Google (Samsung "My calendar"
      // or a local one); the default one first.
      final nonGoogle =
          candidates.where((c) => !isGoogle(c) && !c.readOnly).toList();
      if (nonGoogle.isNotEmpty) {
        final def = nonGoogle.where((c) => c.isDefault).toList();
        if (def.isNotEmpty) return def.first;
        final samsung = nonGoogle.where((c) {
          final accType = (c.accountType ?? '').toLowerCase();
          final name = c.name.toLowerCase();
          return isSamsungAccountType(accType) ||
              name.contains('samsung') ||
              name.contains('мій') ||
              name.contains('календар');
        }).toList();
        if (samsung.isNotEmpty) return samsung.first;
        return nonGoogle.first;
      }

      // 3. Any default writable calendar, then any writable one.
      final defCal =
          candidates.where((c) => c.isDefault && !c.readOnly).toList();
      if (defCal.isNotEmpty) return defCal.first;
      final anyWritable = candidates.where((c) => !c.readOnly).toList();
      if (anyWritable.isNotEmpty) return anyWritable.first;
      return candidates.first;
    } catch (e) {
      debugPrint('[FIND DEVICE SYSTEM CALENDAR ERROR] $e');
      return null;
    }
  }

  /// STRICTLY a Google calendar on the phone, never a Samsung one.
  /// [targetAccountEmail]: the account to prefer.
  Future<DeviceCalendarInfo?> findGoogleCalendar(
      {String? targetAccountEmail}) async {
    if (!supported) return null;
    try {
      if (!await hasCalendarPermissions()) return null;
      final all = await _calendars();
      if (all == null) return null;
      final pool = all.where((c) => !isHolidayOrFeedCalendar(c)).toList();
      final candidates = pool.isNotEmpty ? pool : all;
      final preferred = (targetAccountEmail ??
              SettingsService().cachedSettings.googleCalendarEmail ??
              '')
          .trim()
          .toLowerCase();

      final google = candidates
          .where((c) => isGoogleCalendar(c) && !c.readOnly)
          .toList();
      if (google.isEmpty) {
        final anyGoogle = candidates.where(isGoogleCalendar).toList();
        if (anyGoogle.isEmpty) return null;
        google.addAll(anyGoogle);
      }

      // 1. The calendar of the wanted account.
      if (preferred.isNotEmpty) {
        final exact = google.where((c) {
          final accName = (c.accountName ?? '').trim().toLowerCase();
          final name = c.name.trim().toLowerCase();
          return accName == preferred || name == preferred;
        }).toList();
        if (exact.isNotEmpty) return exact.first;
      }

      // 2. The default Google calendar, else the first one.
      final def = google.where((c) => c.isDefault).toList();
      return def.isNotEmpty ? def.first : google.first;
    } catch (e) {
      debugPrint('[FIND GOOGLE CALENDAR ERROR] $e');
      return null;
    }
  }

  /// The calendar of the target chosen in Settings ('device' or 'google').
  Future<DeviceCalendarInfo?> findActiveCalendar() async {
    final s = SettingsService().cachedSettings;
    if (s.calendarSyncTarget == 'device') return findDeviceSystemCalendar();
    if (s.calendarSyncTarget == 'google') {
      return findGoogleCalendar(targetAccountEmail: s.googleCalendarEmail);
    }
    return null;
  }

  /// The Google calendar of [targetAccountEmail]; the phone calendar when
  /// the target is 'device'.
  Future<DeviceCalendarInfo?> findPrimaryGoogleCalendar(
      {String? targetAccountEmail}) async {
    if (SettingsService().cachedSettings.calendarSyncTarget == 'device') {
      return findDeviceSystemCalendar();
    }
    return findGoogleCalendar(targetAccountEmail: targetAccountEmail);
  }
}
