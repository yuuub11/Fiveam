import 'dart:io';

import 'package:flutter/foundation.dart';

import 'device_calendar_gateway.dart';
import 'settings_service.dart';
import '../../core/utils/error_log.dart';

class PhoneCalendarService {
  static final PhoneCalendarService _instance = PhoneCalendarService._internal();
  factory PhoneCalendarService() => _instance;
  PhoneCalendarService._internal();

  DeviceCalendarGateway get gateway => DeviceCalendarGateway.instance;

  @visibleForTesting
  static bool supportedForTest = false;

  static bool get supported =>
      supportedForTest || (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  Future<bool> hasCalendarPermissions() async {
    if (!supported) return true;
    try {
      if (await gateway.hasAccess()) return true;
      final granted = await gateway.requestAccess();
      if (granted) await Future.delayed(const Duration(milliseconds: 300));
      return granted;
    } catch (e) {
      ErrorLog.note('PHONE CALENDAR PERMISSIONS', e);
      return false;
    }
  }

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

  static bool isSamsungAccountType(String accType) {
    final t = accType.toLowerCase();
    return t.contains('samsung') ||
        t.contains('knox') ||
        t.startsWith('com.sec.') ||
        t.startsWith('com.osp.');
  }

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

  static bool isGoogleCalendar(DeviceCalendarInfo c) {
    if (isSamsungCalendar(c)) return false;
    final accType = (c.accountType ?? '').toLowerCase();
    final accName = (c.accountName ?? '').toLowerCase();
    return accType == 'com.google' ||
        accType.contains('google') ||
        accName.endsWith('@gmail.com');
  }

  Future<DeviceCalendarInfo?> findDeviceSystemCalendar() async {
    if (!supported) return null;
    try {
      if (!await hasCalendarPermissions()) return null;
      final all = await _calendars();
      if (all == null) return null;
      final pool = all.where((c) => !isHolidayOrFeedCalendar(c)).toList();
      final candidates = pool.isNotEmpty ? pool : all;

      const isGoogle = isGoogleCalendar;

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

      final defCal =
          candidates.where((c) => c.isDefault && !c.readOnly).toList();
      if (defCal.isNotEmpty) return defCal.first;
      final anyWritable = candidates.where((c) => !c.readOnly).toList();
      if (anyWritable.isNotEmpty) return anyWritable.first;
      return candidates.first;
    } catch (e) {
      ErrorLog.note('FIND DEVICE SYSTEM CALENDAR', e);
      return null;
    }
  }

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

      if (preferred.isNotEmpty) {
        final exact = google.where((c) {
          final accName = (c.accountName ?? '').trim().toLowerCase();
          final name = c.name.trim().toLowerCase();
          return accName == preferred || name == preferred;
        }).toList();
        if (exact.isNotEmpty) return exact.first;
      }

      final def = google.where((c) => c.isDefault).toList();
      return def.isNotEmpty ? def.first : google.first;
    } catch (e) {
      ErrorLog.note('FIND GOOGLE CALENDAR', e);
      return null;
    }
  }

  Future<DeviceCalendarInfo?> findActiveCalendar() async {
    final s = SettingsService().cachedSettings;
    if (s.calendarSyncTarget == 'device') return findDeviceSystemCalendar();
    if (s.calendarSyncTarget == 'google') {
      return findGoogleCalendar(targetAccountEmail: s.googleCalendarEmail);
    }
    return null;
  }

  Future<DeviceCalendarInfo?> findPrimaryGoogleCalendar(
      {String? targetAccountEmail}) async {
    if (SettingsService().cachedSettings.calendarSyncTarget == 'device') {
      return findDeviceSystemCalendar();
    }
    return findGoogleCalendar(targetAccountEmail: targetAccountEmail);
  }
}
