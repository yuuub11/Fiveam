import 'dart:async';
import '../../core/localization/app_strings.dart';
import '../../core/utils/clock_age.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/stable_hash.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../db/record_store.dart';
import '../../domain/models/planner_entities.dart';
import 'settings_service.dart';
import 'google_calendar_service.dart';
import '../../core/utils/time_format.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/json_list.dart';
import '../../core/utils/lru_cache.dart';
import 'corrupt_copy.dart';
import '../../core/utils/error_log.dart';
import '../../core/utils/text_fold.dart';

class KpiGroupInfo {
  final String groupCode;
  final String groupId;
  final String? faculty;

  const KpiGroupInfo({
    required this.groupCode,
    required this.groupId,
    this.faculty,
  });

  String? operator [](String key) {
    switch (key) {
      case 'groupCode':
      case 'name':
        return groupCode;
      case 'groupId':
      case 'id':
        return groupId;
      case 'faculty':
        return faculty;
      default:
        return null;
    }
  }

  Map<String, dynamic> toMap() => {
    'groupCode': groupCode,
    'groupId': groupId,
    if (faculty != null) 'faculty': faculty,
  };
}

class KpiScheduleService extends ChangeNotifier {
  static final KpiScheduleService _instance = KpiScheduleService._internal();
  factory KpiScheduleService() => _instance;
  KpiScheduleService._internal();

  static const String _baseUrl = 'https://api.campus.kpi.ua/schedule/lessons';
  static const String _groupsUrl = 'https://api.campus.kpi.ua/schedule/groups';
  static const String _cacheKeyPrefix = 'kpi_schedule_cache_v3_';
  static const String _groupsCacheKey = 'kpi_groups_directory_cache_v1';
  static const String zoomLinksKey = 'kpi_zoom_links_v1';
  static const String customLessonsKey = 'kpi_custom_lessons_v1';
  static const String _examsBaseUrl =
      'https://api.campus.kpi.ua/schedule/exams/group';

  @visibleForTesting
  static Map<String, String> get kpiHeaders => kIsWeb
      ? const {'Accept': 'application/json'}
      : const {
          'Accept': 'application/json',
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/131.0 Safari/537.36 Fiveam/1.0',
        };

  static const String _examsCacheKeyPrefix = 'kpi_exams_cache_v1_';
  static const String _customExamsKeyPrefix = 'kpi_custom_exams_v1_';

  static String cacheKeyForGroup(String groupId) =>
      groupId.trim().isEmpty ? '' : '$_cacheKeyPrefix${groupId.trim()}';

  static String examsCacheKey(String groupId) =>
      groupId.trim().isEmpty ? '' : '$_examsCacheKeyPrefix${groupId.trim()}';

  static String customExamsKey(String groupId) =>
      groupId.trim().isEmpty ? '' : '$_customExamsKeyPrefix${groupId.trim()}';

  /// Built-in dictionary of real KPI groups (IDs verified against api.campus.kpi.ua/schedule/groups)
  static const Map<String, KpiGroupInfo> builtInGroups = {
    'МА-62': KpiGroupInfo(
      groupCode: 'МА-62',
      groupId: '6342',
      faculty: 'НН ММІ',
    ),
    'МА-61': KpiGroupInfo(
      groupCode: 'МА-61',
      groupId: '6341',
      faculty: 'НН ММІ',
    ),
    'МА-52': KpiGroupInfo(
      groupCode: 'МА-52',
      groupId: '5537',
      faculty: 'НН ММІ',
    ),
    'МА-51': KpiGroupInfo(
      groupCode: 'МА-51',
      groupId: '5536',
      faculty: 'НН ММІ',
    ),
    'МА-42': KpiGroupInfo(
      groupCode: 'МА-42',
      groupId: '4655',
      faculty: 'НН ММІ',
    ),
    'МА-41': KpiGroupInfo(
      groupCode: 'МА-41',
      groupId: '4654',
      faculty: 'НН ММІ',
    ),
    'МА-32': KpiGroupInfo(
      groupCode: 'МА-32',
      groupId: '3413',
      faculty: 'НН ММІ',
    ),
    'МА-31': KpiGroupInfo(
      groupCode: 'МА-31',
      groupId: '3412',
      faculty: 'НН ММІ',
    ),
    'МВ-61': KpiGroupInfo(
      groupCode: 'МВ-61',
      groupId: '6742',
      faculty: 'НН ММІ',
    ),
    'ІО-61': KpiGroupInfo(groupCode: 'ІО-61', groupId: '6346', faculty: 'ФІОТ'),
    'ІО-62': KpiGroupInfo(groupCode: 'ІО-62', groupId: '6347', faculty: 'ФІОТ'),
    'ІО-63': KpiGroupInfo(groupCode: 'ІО-63', groupId: '6348', faculty: 'ФІОТ'),
    'ІО-64': KpiGroupInfo(groupCode: 'ІО-64', groupId: '6349', faculty: 'ФІОТ'),
    'ІО-65': KpiGroupInfo(groupCode: 'ІО-65', groupId: '6350', faculty: 'ФІОТ'),
    'ІО-51': KpiGroupInfo(groupCode: 'ІО-51', groupId: '5389', faculty: 'ФІОТ'),
    'ІО-52': KpiGroupInfo(groupCode: 'ІО-52', groupId: '5390', faculty: 'ФІОТ'),
    'ІО-53': KpiGroupInfo(groupCode: 'ІО-53', groupId: '5391', faculty: 'ФІОТ'),
    'ІО-54': KpiGroupInfo(groupCode: 'ІО-54', groupId: '5392', faculty: 'ФІОТ'),
    'ІП-61': KpiGroupInfo(groupCode: 'ІП-61', groupId: '6078', faculty: 'ФІОТ'),
    'ІП-62': KpiGroupInfo(groupCode: 'ІП-62', groupId: '6080', faculty: 'ФІОТ'),
    'ІП-63': KpiGroupInfo(groupCode: 'ІП-63', groupId: '6081', faculty: 'ФІОТ'),
    'ІП-64': KpiGroupInfo(groupCode: 'ІП-64', groupId: '6082', faculty: 'ФІОТ'),
    'ІП-65': KpiGroupInfo(groupCode: 'ІП-65', groupId: '6083', faculty: 'ФІОТ'),
    'ІП-66': KpiGroupInfo(groupCode: 'ІП-66', groupId: '6084', faculty: 'ФІОТ'),
    'ІП-51': KpiGroupInfo(groupCode: 'ІП-51', groupId: '5623', faculty: 'ФІОТ'),
    'ІП-52': KpiGroupInfo(groupCode: 'ІП-52', groupId: '5624', faculty: 'ФІОТ'),
    'ІС-61': KpiGroupInfo(groupCode: 'ІС-61', groupId: '6652', faculty: 'ФІОТ'),
    'ІС-62': KpiGroupInfo(groupCode: 'ІС-62', groupId: '6653', faculty: 'ФІОТ'),
    'ІК-61': KpiGroupInfo(groupCode: 'ІК-61', groupId: '6634', faculty: 'ФІОТ'),
    'ІК-62': KpiGroupInfo(groupCode: 'ІК-62', groupId: '6635', faculty: 'ФІОТ'),
    'ІК-63': KpiGroupInfo(groupCode: 'ІК-63', groupId: '6858', faculty: 'ФІОТ'),
    'ІМ-61': KpiGroupInfo(groupCode: 'ІМ-61', groupId: '6148', faculty: 'ФІОТ'),
    'ІМ-62': KpiGroupInfo(groupCode: 'ІМ-62', groupId: '6149', faculty: 'ФІОТ'),
    'ІМ-63': KpiGroupInfo(groupCode: 'ІМ-63', groupId: '6150', faculty: 'ФІОТ'),
    'ІІ-61': KpiGroupInfo(groupCode: 'ІІ-61', groupId: '6676', faculty: 'ФІОТ'),
    'ІІ-62': KpiGroupInfo(groupCode: 'ІІ-62', groupId: '6677', faculty: 'ФІОТ'),
    'КА-61': KpiGroupInfo(
      groupCode: 'КА-61',
      groupId: '6514',
      faculty: 'НН ІПСА',
    ),
    'КА-62': KpiGroupInfo(
      groupCode: 'КА-62',
      groupId: '6515',
      faculty: 'НН ІПСА',
    ),
    'КА-63': KpiGroupInfo(
      groupCode: 'КА-63',
      groupId: '6516',
      faculty: 'НН ІПСА',
    ),
    'КА-64': KpiGroupInfo(
      groupCode: 'КА-64',
      groupId: '6517',
      faculty: 'НН ІПСА',
    ),
    'КА-65': KpiGroupInfo(
      groupCode: 'КА-65',
      groupId: '6518',
      faculty: 'НН ІПСА',
    ),
    'КВ-61': KpiGroupInfo(
      groupCode: 'КВ-61',
      groupId: '5934',
      faculty: 'ФПСПМ',
    ),
    'КВ-62': KpiGroupInfo(
      groupCode: 'КВ-62',
      groupId: '5935',
      faculty: 'ФПСПМ',
    ),
    'КП-61': KpiGroupInfo(
      groupCode: 'КП-61',
      groupId: '6483',
      faculty: 'ФПСПМ',
    ),
    'КП-62': KpiGroupInfo(
      groupCode: 'КП-62',
      groupId: '6484',
      faculty: 'ФПСПМ',
    ),
    'ФІ-61': KpiGroupInfo(
      groupCode: 'ФІ-61',
      groupId: '6209',
      faculty: 'НН ФТІ',
    ),
    'ФЕ-61': KpiGroupInfo(
      groupCode: 'ФЕ-61',
      groupId: '6428',
      faculty: 'НН ФТІ',
    ),
    'ХТ-61': KpiGroupInfo(groupCode: 'ХТ-61', groupId: '6306', faculty: 'ХТФ'),
    'ХТ-62': KpiGroupInfo(groupCode: 'ХТ-62', groupId: '6307', faculty: 'ХТФ'),
  };

  static final Map<String, String> _pairEndTimes = {
    '08:30:00': '10:05:00',
    '10:25:00': '12:00:00',
    '12:20:00': '13:55:00',
    '14:15:00': '15:50:00',
    '16:10:00': '17:45:00',
    '18:05:00': '19:40:00',
    '19:50:00': '21:25:00',
  };

  /// End of a pair that starts at [time] ("HH:mm:ss"): known times from the
  /// table, any other start + 95 min (a KPI pair is 1 h 35 min).
  static String pairEndTime(String time) {
    final known = _pairEndTimes[time];
    if (known != null) return known;
    final start = parseHhmm(time.length >= 5 ? time.substring(0, 5) : time);
    if (start == null) return '10:05:00';
    return '${hhmmFromMinutes((start + 95) % 1440)}:00';
  }

  List<KpiGroupInfo>? _cachedDirectoryGroups;

  /// Requests in flight by URL: screens and the widget asking for the same
  /// schedule at the same moment share one request.
  final Map<String, Future<http.Response>> _requests = {};

  /// One client for all KPI requests: the connection is reused. Made at the
  /// first request (late), not when the service is created.
  late final http.Client _defaultHttp = http.Client();
  http.Client get _http => httpForTest ?? _defaultHttp;

  /// Tests: a fake HTTP client for KPI requests.
  @visibleForTesting
  static http.Client? httpForTest;

  Future<http.Response> _sharedGet(Uri uri, {bool force = false}) {
    final key = uri.toString();
    final have = _requests[key];
    if (have != null) return have;
    // The KPI server failed a moment ago: do not wait for the same timeout
    // on every screen open and widget update; the callers use the saved
    // copy. A refresh the user asks for (force) still tries.
    final failed = _failedAt;
    if (!force &&
        failed != null &&
        !olderThan(failed, _failureBackoff)) {
      return Future.error(
        TimeoutException('KPI server failed recently, not asked again'),
      );
    }
    final request = _http
        .get(uri, headers: kpiHeaders)
        .timeout(const Duration(seconds: 8))
        .then(
          (r) {
            _failedAt = r.statusCode >= 500 ? DateTime.now() : null;
            _refused = r.statusCode == 401 || r.statusCode == 403;
            return r;
          },
          onError: (Object e) {
            _failedAt = DateTime.now();
            _refused = false;
            throw e;
          },
        );
    // Block body: remove() returns this future; an arrow would make
    // whenComplete wait for itself.
    return _requests[key] = request.whenComplete(() {
      _requests.remove(key);
    });
  }

  bool get refusedByKpi => _refused;
  bool _refused = false;

  /// Time of the last failed KPI request (no network, timeout, 5xx).
  DateTime? _failedAt;
  static const Duration _failureBackoff = Duration(minutes: 2);

  /// Decoded copies of the cached JSON: about ten screens and the widget read
  /// it.
  final LruCache<String, (String, Object?)> _decoded = LruCache(16);

  Object? _decode(String cacheKey, String raw) {
    final hit = _decoded[cacheKey];
    if (hit != null && hit.$1 == raw) return hit.$2;
    final value = jsonDecode(raw);
    _decoded[cacheKey] = (raw, value);
    return value;
  }

  Future<void> init() async {
    await getCustomLessons();
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getInt(_cachedWeekNumberKey);
      final savedDay = _readCachedWeekDay(prefs);
      if (cached != null && (cached == 1 || cached == 2) && savedDay != null) {
        final savedMonday = LogicalDateHelper.mondayOf(savedDay);
        final thisMonday =
            LogicalDateHelper.mondayOf(LogicalDateHelper.currentCalendarDate());
        if (LogicalDateHelper.daysBetween(savedMonday, thisMonday).abs() <= 21) {
          _setApiWeek(cached, savedMonday);
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> clearAllCustomData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(customLessonsKey);
    final keys = prefs.getKeys().toList();
    for (final k in keys) {
      if (k.startsWith(_customExamsKeyPrefix) ||
          k.startsWith(_cacheKeyPrefix) ||
          k.startsWith(_examsCacheKeyPrefix)) {
        await prefs.remove(k);
      }
    }
    // The server copies live in RecordStore.
    await RecordStore.removeTexts(
      (k) =>
          k.startsWith(_cacheKeyPrefix) || k.startsWith(_examsCacheKeyPrefix),
    );
    // The decoded copies and the API week belong to the removed data.
    _decoded.clear();
    _copies.clear();
    _parsedCache.clear();
    _lastZoomRaw = null;
    _lastZoomMap = const {};
    _lastCustomLessonsRaw = null;
    _lastCustomLessonsLinks = null;
    _lastCustomLessons = const [];
    _apiCurrentWeek = null;
    notifyListeners();
  }

  /// Normalizes KPI API day strings (crucially `"Вв"` -> `"Вт"`).
  static String normalizeDayName(String rawDay) {
    final trimmed = rawDay.trim();
    final upper = trimmed.toUpperCase();
    switch (upper) {
      case 'ПН':
      case 'ПОНЕДІЛОК':
        return 'Пн';
      case 'ВВ':
      case 'ВТ':
      case 'ВІВТОРОК':
        return 'Вт';
      case 'СР':
      case 'СЕРЕДА':
        return 'Ср';
      case 'ЧТ':
      case 'ЧЕТВЕР':
        return 'Чт';
      case 'ПТ':
      case 'П\'ЯТНИЦЯ':
      case 'ПЯТНИЦЯ':
        return 'Пт';
      case 'СБ':
      case 'СУБОТА':
        return 'Сб';
      case 'НД':
      case 'НЕДІЛЯ':
        return 'Нд';
      default:
        return trimmed;
    }
  }

  static final RegExp _sepRe = RegExp(r'[\s_–—]+');
  static final RegExp _compactGroupRe = RegExp(
    r'^([A-ZА-ЯІЇЄҐ]{2,4})(\d{2}[A-ZА-ЯІЇЄҐ]?)$',
    unicode: true,
  );
  static final RegExp _urlGroupIdRe = RegExp(
    r'[?&]groupId=([A-Za-z0-9_-]+)',
    caseSensitive: false,
  );
  static final RegExp _groupIdSplitRe = RegExp(r'[&#\s]');
  static final RegExp _numericGroupIdRe = RegExp(r'^\d{3,6}$');

  /// Normalizes Cyrillic/Latin group codes (e.g. "MA-61", "io 61", "ip-61", "ма62" -> "МА-61", "ІО-61", "ІП-61", "МА-62").
  static String normalizeGroupCode(String input) {
    var s = input.trim().toUpperCase();
    s = s.replaceAll(_sepRe, '-');

    // Insert hyphen if written like "MA61" or "МА62"
    final compactMatch = _compactGroupRe.firstMatch(s);
    if (compactMatch != null) {
      s = '${compactMatch.group(1)}-${compactMatch.group(2)}';
    }

    final parts = s.split('-');
    if (parts.isNotEmpty) {
      var prefix = parts.first;
      const prefixAliases = {
        'MA': 'МА',
        'MB': 'МВ',
        'MV': 'МВ',
        'IO': 'ІО',
        'IP': 'ІП',
        'IS': 'ІС',
        'IC': 'ІС',
        'IK': 'ІК',
        'IM': 'ІМ',
        'IA': 'ІА',
        'II': 'ІІ',
        'KA': 'КА',
        'KB': 'КВ',
        'KV': 'КВ',
        'KP': 'КП',
        'FI': 'ФІ',
        'FE': 'ФЕ',
        'XT': 'ХТ',
        'HT': 'ХТ',
      };
      if (prefixAliases.containsKey(prefix)) {
        prefix = prefixAliases[prefix]!;
      } else {
        prefix = _latinToCyrillicHomoglyphs(prefix);
      }
      parts[0] = prefix;
      for (var i = 1; i < parts.length; i++) {
        parts[i] = _latinToCyrillicHomoglyphs(parts[i]);
      }
      s = parts.join('-');
    }
    return s;
  }

  static String _latinToCyrillicHomoglyphs(String input) {
    const map = {
      'A': 'А',
      'B': 'В',
      'C': 'С',
      'E': 'Е',
      'H': 'Н',
      'I': 'І',
      'K': 'К',
      'M': 'М',
      'O': 'О',
      'P': 'Р',
      'T': 'Т',
      'X': 'Х',
      'Y': 'У',
    };
    final buffer = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      buffer.write(map[ch] ?? ch);
    }
    return buffer.toString();
  }

  /// Resolves a KPI schedule URL, groupId, or Cyrillic/Latin group code to [KpiGroupInfo].
  Future<KpiGroupInfo?> resolveGroupInput(String input) async {
    final raw = input.trim();
    if (raw.isEmpty) return null;

    // 1. Check if input is a URL containing groupId=... or a pure numeric groupId
    String? extractedGroupId;
    final urlGroupIdMatch = _urlGroupIdRe.firstMatch(raw);

    if (urlGroupIdMatch != null) {
      extractedGroupId = urlGroupIdMatch.group(1)?.trim();
    } else if (raw.contains('groupId=')) {
      final after = raw.split('groupId=').last;
      extractedGroupId = after.split(_groupIdSplitRe).first.trim();
    } else if (_numericGroupIdRe.hasMatch(raw)) {
      extractedGroupId = raw;
    }

    if (extractedGroupId != null && extractedGroupId.isNotEmpty) {
      // Check built-in dictionary by ID first
      for (final entry in builtInGroups.values) {
        if (entry.groupId == extractedGroupId) {
          return entry;
        }
      }
      // Query live/cached groups directory to resolve group name from ID
      final groups = await fetchAvailableGroups();
      for (final g in groups) {
        if (g.groupId == extractedGroupId) {
          return g;
        }
      }
      return KpiGroupInfo(
        groupCode: 'КПІ-$extractedGroupId',
        groupId: extractedGroupId,
      );
    }

    // 2. Input is a group code in Cyrillic or Latin (e.g. "МА-61", "MA-61", "ІО-61")
    final normalizedCode = normalizeGroupCode(raw);

    // Check live/cached groups directory first so any KPI group on campus works
    final directoryGroups = await fetchAvailableGroups();
    for (final g in directoryGroups) {
      if (normalizeGroupCode(g.groupCode) == normalizedCode) {
        return g;
      }
    }

    // Fallback to built-in KPI groups dictionary
    if (builtInGroups.containsKey(normalizedCode)) {
      return builtInGroups[normalizedCode];
    }

    return null;
  }

  /// Fetches and caches the full KPI groups directory from `https://api.campus.kpi.ua/schedule/groups`,
  /// merged with [builtInGroups] so offline resolution always works.
  Future<List<KpiGroupInfo>> fetchAvailableGroups({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh &&
        _cachedDirectoryGroups != null &&
        _cachedDirectoryGroups!.isNotEmpty) {
      return _cachedDirectoryGroups!;
    }

    if (!forceRefresh) {
      final cachedStr = await RecordStore.readText(_groupsCacheKey);
      if (cachedStr != null && cachedStr.isNotEmpty) {
        try {
          final parsed = _parseGroupsListJson(jsonDecode(cachedStr));
          if (parsed.isNotEmpty) {
            _groupsFailed = false;
            _cachedDirectoryGroups = _mergeWithBuiltInGroups(parsed);
            return _cachedDirectoryGroups!;
          }
        } catch (_) {}
      }
    }

    try {
      // Shared with any other request for the same list at the same moment.
      final response = await _sharedGet(
        Uri.parse(_groupsUrl),
        force: forceRefresh,
      );
      if (response.statusCode == 200) {
        final bodyStr = utf8.decode(response.bodyBytes);
        final decoded = jsonDecode(bodyStr);
        final parsed = _parseGroupsListJson(decoded);
        if (parsed.isNotEmpty) {
          _groupsFailed = false;
          await RecordStore.writeText(_groupsCacheKey, bodyStr);
          _cachedDirectoryGroups = _mergeWithBuiltInGroups(parsed);
          return _cachedDirectoryGroups!;
        }
      }
    } catch (_) {}

    _groupsFailed = true;
    // Fallback only for this call: not cached, so the next call asks the
    // server again (a failed request must not hide the full list for good).
    return builtInGroups.values.toList();
  }

  List<KpiGroupInfo> _parseGroupsListJson(dynamic decoded) {
    final list = <KpiGroupInfo>[];
    if (decoded is List) {
      for (final item in decoded) {
        if (item is Map) {
          final id = item['id']?.toString().trim() ?? '';
          final name = item['name']?.toString().trim() ?? '';
          final faculty = item['faculty']?.toString().trim();
          if (id.isNotEmpty && name.isNotEmpty) {
            list.add(
              KpiGroupInfo(
                groupCode: name,
                groupId: id,
                faculty: (faculty != null && faculty.isNotEmpty)
                    ? faculty
                    : null,
              ),
            );
          }
        }
      }
    }
    return list;
  }

  List<KpiGroupInfo> _mergeWithBuiltInGroups(List<KpiGroupInfo> remoteGroups) {
    final byCode = <String, KpiGroupInfo>{};
    for (final b in builtInGroups.values) {
      byCode[b.groupCode.toUpperCase()] = b;
    }
    for (final r in remoteGroups) {
      byCode[r.groupCode.toUpperCase()] = r;
    }
    final merged = byCode.values.toList();
    merged.sort((a, b) => a.groupCode.compareTo(b.groupCode));
    return merged;
  }

  /// Returns the canonical KPI pair number (1..7) for a given start time string (e.g. '08:30:00' -> 1, '10:25:00' -> 2).
  static int getPairNumber(String rawTime) {
    final clean = rawTime.trim();
    final short = clean.length >= 5 ? clean.substring(0, 5) : clean;
    switch (short) {
      case '08:30':
      case '8:30':
        return 1;
      case '10:25':
        return 2;
      case '12:20':
        return 3;
      case '14:15':
        return 4;
      case '16:10':
        return 5;
      case '18:05':
        return 6;
      case '19:50':
        return 7;
      default:
        final parts = short.split(':');
        final hour = int.tryParse(parts.first) ?? 8;
        if (hour < 10) return 1;
        if (hour < 12) return 2;
        if (hour < 14) return 3;
        if (hour < 16) return 4;
        if (hour < 18) return 5;
        // Pair 6 starts 18:05, pair 7 at 19:50.
        return hour < 19 ? 6 : 7;
    }
  }

  /// Finds time slots (`week|day|time`) where 2 or more distinct subjects overlap at the exact same time
  /// (KPI elective / selective course blocks, e.g. Ф-каталог / ЗВО).
  static Map<String, List<String>> findOverlappingElectiveSlots(
    List<KpiLesson> lessons,
  ) {
    final slotToSubjects = <String, Set<String>>{};
    for (final l in lessons) {
      final shortTime = l.time.length >= 5 ? l.time.substring(0, 5) : l.time;
      final key = '${l.week}|${normalizeDayName(l.day)}|$shortTime';
      slotToSubjects.putIfAbsent(key, () => <String>{}).add(l.name.trim());
    }
    final overlapping = <String, List<String>>{};
    slotToSubjects.forEach((key, subjects) {
      if (subjects.length > 1) {
        final sorted = subjects.toList()..sort(compareUk);
        overlapping[key] = sorted;
      }
    });
    return overlapping;
  }

  /// Class links or own classes came from another device: screens and the
  /// widget reload.
  void changedElsewhere() => notifyListeners();

  /// When a fetch of a group last failed. In memory only: a restart tries
  /// again.
  final Map<String, DateTime> _failedFetchAt = {};

  /// Cache keys whose last request got no usable answer.
  final Set<String> _serverFailed = {};

  /// Cache keys with no answer and no saved copy: "empty" is not known.
  final Set<String> _missing = {};

  /// The last schedule request of [groupId] failed.
  bool scheduleRequestFailed(String groupId) =>
      _serverFailed.contains(cacheKeyForGroup(groupId.trim()));

  bool scheduleMissing(String groupId) =>
      _missing.contains(cacheKeyForGroup(groupId.trim()));

  ({DateTime? day, bool builtIn})? shownCopy(String groupId) =>
      _copies[cacheKeyForGroup(groupId.trim())];

  ({DateTime? day, bool builtIn})? shownExamsCopy(String groupId) =>
      _copies[examsCacheKey(groupId.trim())];

  final Map<String, ({DateTime? day, bool builtIn})> _copies = {};

  static final DateTime builtInCopyDay = DateTime(2026, 12, 1);

  void _setCopy(SharedPreferences prefs, String cacheKey) {
    final at = prefs.getInt('${cacheKey}_fetched_at');
    _copies[cacheKey] = (
      day: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at),
      builtIn: false,
    );
  }

  /// The same for the exams of [groupId].
  bool examsMissing(String groupId) =>
      _missing.contains(examsCacheKey(groupId.trim()));

  /// The last group list request failed: a group may exist but not be found.
  bool get groupsRequestFailed => _groupsFailed;
  bool _groupsFailed = false;

  void _setAnswered(String cacheKey) {
    _serverFailed.remove(cacheKey);
    _missing.remove(cacheKey);
    _copies.remove(cacheKey);
  }

  /// A schedule body, not an error object sent with status 200.
  static bool _isScheduleBody(dynamic decoded) =>
      decoded is List ||
      (decoded is Map &&
          (decoded['data'] is Map || decoded.values.any((v) => v is List)));

  static const _retryFailedFetchAfter = Duration(minutes: 10);

  Future<List<KpiLesson>> fetchSchedule({
    String? groupId,
    bool forceRefresh = false,
    bool includeHidden = false,
  }) async {
    final configuredGroupId = SettingsService().cachedSettings.groupId.trim();
    final effectiveGroupId = (groupId != null && groupId.trim().isNotEmpty)
        ? groupId.trim()
        : configuredGroupId;

    final zoomLinks = await getZoomLinks();
    final customLessons = await getCustomLessons(zoomLinks: zoomLinks);

    // On fresh install before the user selects a group in Settings, return only custom lessons
    if (effectiveGroupId.isEmpty) {
      return _filterHidden(customLessons, includeHidden: includeHidden);
    }

    final cacheKey = cacheKeyForGroup(effectiveGroupId);
    final prefs = await SharedPreferences.getInstance();

    if (!forceRefresh && _isFresh(prefs, cacheKey)) {
      final cachedJson = await RecordStore.readText(cacheKey);
      if (cachedJson != null && cachedJson.trim().isNotEmpty) {
        try {
          final parsed = _parseKpiJson(
            _decode(cacheKey, cachedJson),
            zoomLinks,
          );
          if (parsed.isNotEmpty) {
            return _filterHidden(
              _mergeLessons(_active(parsed), customLessons),
              includeHidden: includeHidden,
            );
          }
        } catch (_) {}
      }
    }

    // A failed fetch is not tried again for a while (the widget and the
    // screens ask often): offline, the saved copy is used without waiting.
    final failedAt = _failedFetchAt[cacheKey];
    final recentlyFailed =
        !forceRefresh &&
        failedAt != null &&
        !olderThan(failedAt, _retryFailedFetchAfter);
    if (!recentlyFailed) {
      var answered = false;
      try {
        final response = await _sharedGet(
          Uri.parse(
            _baseUrl,
          ).replace(queryParameters: {'groupId': effectiveGroupId}),
          force: forceRefresh,
        );
        _failedFetchAt[cacheKey] = DateTime.now();
        if (response.statusCode == 200) {
          final bodyStr = utf8.decode(response.bodyBytes);
          final decoded = _decode(cacheKey, bodyStr);
          final parsed = _parseKpiJson(decoded, zoomLinks);
          answered = _isScheduleBody(decoded);
          if (parsed.isNotEmpty) {
            _setAnswered(cacheKey);
            _failedFetchAt.remove(cacheKey);
            await RecordStore.writeText(cacheKey, bodyStr);
            await _markFetched(prefs, cacheKey);
            return _filterHidden(
              _mergeLessons(_active(parsed), customLessons),
              includeHidden: includeHidden,
            );
          }
        }
      } catch (e) {
        _failedFetchAt[cacheKey] = DateTime.now();
        ErrorLog.note('KPI SCHEDULE FETCH', e);
        // No network: the saved copy below is used (one fallback for both).
      }
      if (answered) {
        _setAnswered(cacheKey);
      } else {
        _serverFailed.add(cacheKey);
      }
    }

    // No network, or the server answered with an error: use the last saved
    // copy if there is one.
    final staleJson = await RecordStore.readText(cacheKey);
    if (staleJson != null && staleJson.trim().isNotEmpty) {
      try {
        final parsed = _parseKpiJson(_decode(cacheKey, staleJson), zoomLinks);
        if (parsed.isNotEmpty) {
          final active = _active(parsed);
          final failed = _serverFailed.contains(cacheKey);
          if (failed && active.isEmpty) {
            _missing.add(cacheKey);
          } else {
            _missing.remove(cacheKey);
          }
          if (failed) _setCopy(prefs, cacheKey);
          return _filterHidden(
            _mergeLessons(active, customLessons),
            includeHidden: includeHidden,
          );
        }
      } catch (_) {}
    }

    // Complete real offline fallback for МА-62 (6342) and МА-61 (6341)
    final seed = _active(
      await _getSeedSchedule(zoomLinks, groupId: effectiveGroupId),
    );
    if (seed.isEmpty && _serverFailed.contains(cacheKey)) {
      _missing.add(cacheKey);
    } else {
      _missing.remove(cacheKey);
    }
    if (seed.isNotEmpty && _serverFailed.contains(cacheKey)) {
      _copies[cacheKey] = (day: builtInCopyDay, builtIn: true);
    }
    return _filterHidden(
      _mergeLessons(seed, customLessons),
      includeHidden: includeHidden,
    );
  }

  /// schedule.kpi.ua rule: a pair with a `dates` list happens only on those
  /// days. When all of them are before [today], the pair is not shown.
  /// Pairs without dates repeat every week.
  static List<KpiLesson> activeLessons(
    List<KpiLesson> lessons,
    DateTime today,
  ) {
    final todayKey = LogicalDateHelper.formatKey(today);
    return lessons
        .where(
          (l) =>
              l.dates.isEmpty || l.dates.any((d) => d.compareTo(todayKey) >= 0),
        )
        .toList();
  }

  List<KpiLesson> _active(List<KpiLesson> parsed) =>
      activeLessons(parsed, LogicalDateHelper.currentCalendarDate());

  List<KpiLesson> _filterHidden(
    List<KpiLesson> lessons, {
    required bool includeHidden,
  }) {
    if (includeHidden) return lessons;
    final hidden = SettingsService().cachedSettings.hiddenSubjects
        .map((s) => s.trim().toLowerCase())
        .toSet();
    if (hidden.isEmpty) return lessons;
    return lessons
        .where((l) => !hidden.contains(l.name.trim().toLowerCase()))
        .toList();
  }

  /// Teacher names of one pair; merged subgroup pairs hold "A / B".
  static List<String> splitLecturers(String? lecturer) => [
    for (final p in (lecturer ?? '').split(' / '))
      if (p.trim().isNotEmpty) p.trim(),
  ];

  /// Subject -> teacher -> pair types ("Лек", "Прак", "Лаб") in [lessons],
  /// for every subject that has a teacher.
  static Map<String, Map<String, Set<String>>> teachersBySubject(
    List<KpiLesson> lessons,
  ) {
    final all = <String, Map<String, Set<String>>>{};
    for (final l in lessons) {
      for (final who in splitLecturers(l.lecturer)) {
        all
            .putIfAbsent(l.name.trim(), () => {})
            .putIfAbsent(who, () => <String>{})
            .add(l.type.trim());
      }
    }
    return all;
  }

  List<KpiLesson> _mergeLessons(
    List<KpiLesson> baseLessons,
    List<KpiLesson> customLessons,
  ) {
    final merged = List<KpiLesson>.from(baseLessons);
    final existingIds = merged.map((l) => l.id).toSet();
    for (final custom in customLessons) {
      if (!existingIds.contains(custom.id)) {
        merged.add(custom);
        existingIds.add(custom.id);
      }
    }
    return merged;
  }

  String? _lastCustomLessonsRaw;
  Map<String, String>? _lastCustomLessonsLinks;
  List<KpiLesson> _lastCustomLessons = const [];

  /// Persistent custom lessons stored under 'kpi_custom_lessons_v1'
  Future<List<KpiLesson>> getCustomLessons({
    Map<String, String>? zoomLinks,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString(customLessonsKey);
    if (jsonStr == null || jsonStr.trim().isEmpty) {
      _lastCustomLessonsRaw = null;
      _lastCustomLessonsLinks = null;
      _lastCustomLessons = const [];
      return [];
    }
    final links = zoomLinks ?? await getZoomLinks();
    if (_lastCustomLessonsRaw == jsonStr &&
        _lastCustomLessonsLinks != null &&
        mapEquals(_lastCustomLessonsLinks, links)) {
      return List.of(_lastCustomLessons);
    }
    try {
      final decoded = jsonDecode(jsonStr);
      // One broken lesson is skipped; the others still show.
      final lessons = decodeEach(
        decoded,
        KpiLesson.fromMap,
        onSkip: (e) => ErrorLog.note('KPI CUSTOM LESSONS: skipped', e),
      );
      final resolved = lessons.map((rawLesson) {
        final normalizedDay = normalizeDayName(rawLesson.day);
        // The user removed the link of this very class: its own one too.
        bool removed(String time) =>
            links[buildExactLessonKey(
              week: rawLesson.week,
              day: normalizedDay,
              time: time,
              name: rawLesson.name,
            )] ==
            '__NONE__';
        final resolvedZoom =
            resolveZoomLink(
              links,
              lessonId: rawLesson.id,
              week: rawLesson.week,
              day: normalizedDay,
              time: rawLesson.time,
              type: rawLesson.type,
              name: rawLesson.name,
            ) ??
            (removed(rawLesson.time) ? null : rawLesson.zoomUrl);
        return KpiLesson(
          id: rawLesson.id,
          name: rawLesson.name,
          type: rawLesson.type,
          time: rawLesson.time,
          endTime: rawLesson.endTime,
          lecturer: rawLesson.lecturer,
          location: rawLesson.location,
          dates: rawLesson.dates,
          week: rawLesson.week,
          day: normalizedDay,
          zoomUrl: resolvedZoom,
        );
      }).toList();
      _lastCustomLessonsRaw = jsonStr;
      _lastCustomLessonsLinks = Map.of(links);
      _lastCustomLessons = resolved;
      return List.of(resolved);
    } catch (e) {
      ErrorLog.note('KPI CUSTOM LESSONS LOAD', e);
      return [];
    }
  }

  /// The stored custom lessons as saved (no resolved Zoom links, no day
  /// normalising), for read-change-write. Unreadable text is kept under
  /// `<key>_backup` before it is replaced.
  Future<List<KpiLesson>> _storedCustomLessons(SharedPreferences prefs) async {
    final raw = prefs.getString(customLessonsKey);
    if (raw == null || raw.trim().isEmpty) return [];
    var bad = false;
    List<KpiLesson> out;
    try {
      out = decodeEach(
        jsonDecode(raw),
        KpiLesson.fromMap,
        onSkip: (_) => bad = true,
      );
    } catch (_) {
      bad = true;
      out = [];
    }
    // Every different broken copy is kept (not only the first), as the
    // other stores do: a later write replaces the text.
    if (bad) {
      try {
        await keepCorruptCopy(prefs, customLessonsKey, raw);
      } catch (_) {}
    }
    return out;
  }

  Future<void> addCustomLesson(KpiLesson lesson) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await _storedCustomLessons(prefs);
    final existingIdx = current.indexWhere((l) => l.id == lesson.id);
    if (existingIdx != -1) {
      current[existingIdx] = lesson;
    } else {
      current.add(lesson);
    }
    await prefs.setString(
      customLessonsKey,
      jsonEncode(current.map((l) => l.toMap()).toList()),
    );
    notifyListeners();
  }

  Future<void> deleteCustomLesson(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await _storedCustomLessons(prefs);
    current.removeWhere((l) => l.id == id);
    await prefs.setString(
      customLessonsKey,
      jsonEncode(current.map((l) => l.toMap()).toList()),
    );
    notifyListeners();
  }

  /// Clears the cached schedule and exams for a group (e.g. when removed by the user in Settings).
  Future<void> clearGroupSchedule({String? groupId}) async {
    final effectiveGroupId = (groupId != null && groupId.trim().isNotEmpty)
        ? groupId.trim()
        : SettingsService().cachedSettings.groupId.trim();
    if (effectiveGroupId.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final cKey = cacheKeyForGroup(effectiveGroupId);
      if (cKey.isNotEmpty) {
        await RecordStore.writeText(cKey, null);
        await prefs.remove('${cKey}_fetched_at');
      }
      final eKey = examsCacheKey(effectiveGroupId);
      if (eKey.isNotEmpty) {
        await RecordStore.writeText(eKey, null);
        await prefs.remove('${eKey}_fetched_at');
      }
      // Their decoded copies go too.
      _decoded.remove(cKey);
      _decoded.remove(eKey);
      _copies.remove(cKey);
      _copies.remove(eKey);
    }
    notifyListeners();
  }

  /// Retrieves custom exams stored locally for a group.
  Future<List<KpiExam>> getCustomExams({String? groupId}) async {
    final effectiveGroupId = groupId?.trim().isNotEmpty == true
        ? groupId!.trim()
        : SettingsService().cachedSettings.groupId.trim();
    if (effectiveGroupId.isEmpty) return [];
    final prefs = await SharedPreferences.getInstance();
    final key = customExamsKey(effectiveGroupId);
    final jsonStr = prefs.getString(key);
    if (jsonStr == null || jsonStr.trim().isEmpty) return [];
    // Broken text or items: keep every different raw copy, because
    // add/delete write the readable rest over it (as for the custom lessons).
    Future<void> keepBackup() => keepCorruptCopy(prefs, key, jsonStr);

    try {
      var broken = false;
      final list = decodeEach(
        jsonDecode(jsonStr),
        KpiExam.fromMap,
        onSkip: (e) {
          broken = true;
          ErrorLog.note('KPI CUSTOM EXAMS: skipped', e);
        },
      );
      if (broken) await keepBackup();
      return list;
    } catch (e) {
      ErrorLog.note('KPI CUSTOM EXAMS LOAD', e);
      await keepBackup();
      return [];
    }
  }

  /// Adds or updates a custom exam for a group.
  Future<void> addCustomExam(KpiExam exam, {String? groupId}) async {
    final effectiveGroupId = groupId?.trim().isNotEmpty == true
        ? groupId!.trim()
        : SettingsService().cachedSettings.groupId.trim();
    if (effectiveGroupId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final current = await getCustomExams(groupId: effectiveGroupId);
    final existingIdx = current.indexWhere((e) => e.id == exam.id);
    if (existingIdx != -1) {
      current[existingIdx] = exam;
    } else {
      current.add(exam);
    }
    await prefs.setString(
      customExamsKey(effectiveGroupId),
      jsonEncode(current.map((e) => e.toMap()).toList()),
    );
    notifyListeners();
  }

  /// Deletes a custom exam for a group.
  Future<void> deleteCustomExam(String examId, {String? groupId}) async {
    final effectiveGroupId = groupId?.trim().isNotEmpty == true
        ? groupId!.trim()
        : SettingsService().cachedSettings.groupId.trim();
    if (effectiveGroupId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final current = await getCustomExams(groupId: effectiveGroupId);
    current.removeWhere((e) => e.id == examId);
    await prefs.setString(
      customExamsKey(effectiveGroupId),
      jsonEncode(current.map((e) => e.toMap()).toList()),
    );
    notifyListeners();
    // The exam's phone calendar event goes too.
    unawaited(GoogleCalendarService().deleteExamEvent(examId));
  }

  /// Fetches exam session schedule for a KPI group from official Campus API,
  /// with offline caching and custom exam support.
  /// Saved API answers are used for 6 hours, then fetched again.
  static const Duration _cacheTtl = Duration(hours: 6);

  bool _isFresh(SharedPreferences prefs, String cacheKey) {
    final at = prefs.getInt('${cacheKey}_fetched_at');
    if (at == null) return false;
    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(at),
    );
    return !age.isNegative && age < _cacheTtl;
  }

  Future<void> _markFetched(SharedPreferences prefs, String cacheKey) => prefs
      .setInt('${cacheKey}_fetched_at', DateTime.now().millisecondsSinceEpoch);

  Future<List<KpiExam>> fetchExams({
    String? groupId,
    bool forceRefresh = false,
  }) async {
    final effectiveGroupId = groupId?.trim().isNotEmpty == true
        ? groupId!.trim()
        : SettingsService().cachedSettings.groupId.trim();

    if (effectiveGroupId.isEmpty) return [];

    final prefs = await SharedPreferences.getInstance();
    final cacheKey = examsCacheKey(effectiveGroupId);
    final customExams = await getCustomExams(groupId: effectiveGroupId);
    final zoomLinks = await getZoomLinks();

    if (!forceRefresh && _isFresh(prefs, cacheKey)) {
      final cachedJson = await RecordStore.readText(cacheKey);
      if (cachedJson != null && cachedJson.trim().isNotEmpty) {
        try {
          final parsed = _parseExamsJson(
            _decode(cacheKey, cachedJson),
            zoomLinks,
          );
          // An empty answer is an answer too (no session now): serve it
          // from the cache instead of asking the server on every open.
          return _mergeExams(parsed, customExams);
        } catch (_) {}
      }
    }

    try {
      final response = await _sharedGet(
        Uri.parse(
          _examsBaseUrl,
        ).replace(queryParameters: {'groupId': effectiveGroupId}),
        force: forceRefresh,
      );
      if (response.statusCode == 200) {
        final bodyStr = utf8.decode(response.bodyBytes);
        final decoded = _decode(cacheKey, bodyStr);
        // Only a real exam list is cached: a 200 error object must not
        // replace the saved exams for 6 hours.
        final isList =
            decoded is List || (decoded is Map && decoded['data'] is List);
        if (isList) {
          final parsed = _parseExamsJson(decoded, zoomLinks);
          _setAnswered(cacheKey);
          await RecordStore.writeText(cacheKey, bodyStr);
          await _markFetched(prefs, cacheKey);
          return _mergeExams(parsed, customExams);
        }
      }
    } catch (e) {
      ErrorLog.note('KPI EXAMS FETCH', e);
    }

    var hasCopy = false;
    // Server error, bad answer or no network: the saved (old) exams.
    final cachedJson = await RecordStore.readText(cacheKey);
    if (cachedJson != null && cachedJson.trim().isNotEmpty) {
      try {
        final parsed = _parseExamsJson(
          _decode(cacheKey, cachedJson),
          zoomLinks,
        );
        // A saved empty list is an answer too.
        hasCopy = true;
        _missing.remove(cacheKey);
        _setCopy(prefs, cacheKey);
        if (parsed.isNotEmpty) {
          return _mergeExams(parsed, customExams);
        }
      } catch (_) {}
    }

    if (!hasCopy) _missing.add(cacheKey);

    if (customExams.isNotEmpty) {
      return customExams..sort(compareExams);
    }

    return [];
  }

  /// By day, then by time: own exams are stored at 00:00 with the time apart.
  static int compareExams(KpiExam a, KpiExam b) {
    int day(KpiExam e) =>
        e.date.year * 10000 + e.date.month * 100 + e.date.day;
    int time(KpiExam e) =>
        parseHhmm(e.time ?? '') ?? e.date.hour * 60 + e.date.minute;
    final d = day(a).compareTo(day(b));
    return d != 0 ? d : time(a).compareTo(time(b));
  }

  List<KpiExam> _mergeExams(List<KpiExam> api, List<KpiExam> custom) {
    final map = <String, KpiExam>{};
    for (final e in api) {
      map[e.id] = e;
    }
    for (final e in custom) {
      map[e.id] = e;
    }
    final list = map.values.toList();
    list.sort(compareExams);
    return list;
  }

  /// Public wrapper around [_parseExamsJson] for tests.
  List<KpiExam> parseExamsJson(
    dynamic decoded, [
    Map<String, String> zoomLinks = const {},
  ]) => _parseExamsJson(decoded, zoomLinks);

  List<KpiExam> _parseExamsJson(
    dynamic decoded,
    Map<String, String> zoomLinks,
  ) {
    if (decoded == null) return [];
    final List<dynamic> rawList = decoded is List
        ? decoded
        : (decoded is Map && decoded['data'] is List
              ? decoded['data'] as List
              : []);
    final result = <KpiExam>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final subject =
          (item['subject'] ?? item['name'] ?? item['discipline'] ?? '')
              .toString()
              .trim();
      final dateStr = (item['date'] ?? '').toString();
      // "2026-12-14T08:30:00" is Kyiv time without a zone: keep it as is.
      final parsedDate = DateTime.tryParse(dateStr);
      if (subject.isEmpty || parsedDate == null) continue;
      final id = (item['id'] ?? '$subject|$dateStr').toString();
      final explicitTime = (item['time'] ?? item['startTime'] ?? '')
          .toString()
          .trim();
      final time = explicitTime.isNotEmpty
          ? explicitTime.substring(
              0,
              explicitTime.length >= 5 ? 5 : explicitTime.length,
            )
          : hhmmOf(parsedDate);
      final lecturerObj = item['lecturer'];
      final lecturer =
          (item['lecturerName'] is String &&
              (item['lecturerName'] as String).trim().isNotEmpty)
          ? (item['lecturerName'] as String).trim()
          : lecturerObj is Map
          ? (lecturerObj['name'] ?? '').toString().trim()
          : (item['teacher'] ?? '').toString().trim();
      final roomRaw = item['room'];
      final room = roomRaw is Map
          ? (roomRaw['title'] ?? roomRaw['name'] ?? '').toString().trim()
          : (roomRaw ?? item['auditory'] ?? '').toString().trim();
      final rawType = (item['type'] ?? '').toString().toLowerCase();
      final lowerSubject = subject.toLowerCase();
      final type =
          rawType.contains('assess') ||
              rawType.contains('credit') ||
              lowerSubject.contains('(залік)')
          ? 'Залік'
          : rawType.contains('consult') || lowerSubject.contains('консультац')
          ? 'Консультація'
          : 'Екзамен';
      // The link is saved under the subject as written (saveZoomLink); the
      // lower-case key is kept for links saved by older versions.
      final zoom =
          zoomLinks[subject] ??
          zoomLinks[subject.trim()] ??
          zoomLinks[subject.toLowerCase()] ??
          '';
      result.add(
        KpiExam(
          id: id,
          subject: subject,
          date: parsedDate,
          time: time,
          type: type,
          lecturerName: lecturer,
          room: room,
          zoomUrl: zoom.isNotEmpty ? zoom : null,
        ),
      );
    }
    return result;
  }

  /// Public wrapper around [_parseKpiJson] for direct testing and inspection.
  List<KpiLesson> parseKpiJson(
    dynamic json, [
    Map<String, String> zoomLinks = const {},
  ]) {
    return _parseKpiJson(json, zoomLinks);
  }

  /// The last parses: the same decoded JSON with the same Zoom links gives the
  /// same lessons.
  final List<(Object?, Map<String, String>, List<KpiLesson>)> _parsedCache = [];

  List<KpiLesson> _parseKpiJson(dynamic json, Map<String, String> zoomLinks) {
    for (final (src, links, lessons) in _parsedCache) {
      if (identical(src, json) && mapEquals(links, zoomLinks)) {
        return List.of(lessons);
      }
    }
    final lessons = _parseKpiJsonUncached(json, zoomLinks);
    _parsedCache.insert(0, (json, Map.of(zoomLinks), lessons));
    if (_parsedCache.length > 4) _parsedCache.removeLast();
    return List.of(lessons);
  }

  List<KpiLesson> _parseKpiJsonUncached(
    dynamic json,
    Map<String, String> zoomLinks,
  ) {
    if (json is! Map) return [];
    final Map<String, KpiLesson> mergedBySlot = {};

    void processWeek(List? weekDays, int weekNumber) {
      if (weekDays == null) return;
      for (final dayObj in weekDays) {
        if (dayObj is! Map) continue;
        // A field of an unexpected type skips that day or pair only: a
        // cast that throws lost the whole schedule before.
        final rawDay = dayObj['day'] is String ? dayObj['day'] as String : '';
        final dayName = normalizeDayName(rawDay);
        final pairs = dayObj['pairs'] is List ? dayObj['pairs'] as List : const [];

        for (final pair in pairs) {
          if (pair is! Map) continue;
          final KpiLesson parsed;
          try {
            parsed = _parsePair(pair, dayName, weekNumber, zoomLinks);
          } catch (e) {
            ErrorLog.note('KPI SCHEDULE: pair skipped', e);
            continue;
          }
          final slotKey =
              '${parsed.week}|${parsed.day.toUpperCase()}|${parsed.time}|${parsed.name.trim()}|${parsed.type.trim().toUpperCase()}';

          final existing = mergedBySlot[slotKey];
          if (existing == null) {
            mergedBySlot[slotKey] = parsed;
          } else {
            // Merge subgroup lecturers with " / "
            final lecturers = <String>[];
            if (existing.lecturer != null &&
                existing.lecturer!.trim().isNotEmpty) {
              for (final part in existing.lecturer!.split(' / ')) {
                final clean = part.trim();
                if (clean.isNotEmpty && !lecturers.contains(clean)) {
                  lecturers.add(clean);
                }
              }
            }
            if (parsed.lecturer != null && parsed.lecturer!.trim().isNotEmpty) {
              for (final part in parsed.lecturer!.split(' / ')) {
                final clean = part.trim();
                if (clean.isNotEmpty && !lecturers.contains(clean)) {
                  lecturers.add(clean);
                }
              }
            }

            // Merge locations if different
            final locations = <String>[];
            if (existing.location != null &&
                existing.location!.trim().isNotEmpty) {
              locations.add(existing.location!.trim());
            }
            if (parsed.location != null &&
                parsed.location!.trim().isNotEmpty &&
                !locations.contains(parsed.location!.trim())) {
              locations.add(parsed.location!.trim());
            }

            // Merge dates preserving order. If one variant repeats every
            // week (no dates), the merged pair repeats every week too.
            final mergedDates = <String>[];
            if (existing.dates.isNotEmpty && parsed.dates.isNotEmpty) {
              mergedDates.addAll(existing.dates);
              for (final d in parsed.dates) {
                if (!mergedDates.contains(d)) mergedDates.add(d);
              }
              mergedDates.sort();
            }

            mergedBySlot[slotKey] = KpiLesson(
              id: existing.id,
              name: existing.name,
              type: existing.type,
              time: existing.time,
              endTime: existing.endTime,
              lecturer: lecturers.isEmpty ? null : lecturers.join(' / '),
              location: locations.isEmpty ? null : locations.join(' / '),
              dates: mergedDates,
              week: existing.week,
              day: existing.day,
              zoomUrl: existing.zoomUrl ?? parsed.zoomUrl,
            );
          }
        }
      }
    }

    List? listOf(Object? v) => v is List ? v : null;
    processWeek(listOf(json['scheduleFirstWeek']), 1);
    processWeek(listOf(json['scheduleSecondWeek']), 2);

    return mergedBySlot.values.toList();
  }

  KpiLesson _parsePair(
    dynamic pair,
    String day,
    int week,
    Map<String, String> zoomLinks,
  ) {
    final normalizedDay = normalizeDayName(day);
    final name = (pair['name'] as String?)?.trim() ?? 'Пара';
    final time = (pair['time'] as String?)?.trim() ?? '08:30:00';
    final endTime = pairEndTime(time);
    final type = (pair['type'] as String?)?.trim() ?? 'Лек';
    final rawLecturer = pair['lecturer'] is Map
        ? (pair['lecturer']['name'] as String?)?.trim()
        : null;
    final lecturer = (rawLecturer != null && rawLecturer.isNotEmpty)
        ? rawLecturer
        : null;
    final rawLocation = pair['location'] is Map
        ? (pair['location']['title'] as String?)?.trim()
        : null;
    final location = (rawLocation != null && rawLocation.isNotEmpty)
        ? rawLocation
        : null;
    final dates =
        (pair['dates'] as List?)?.map((d) => d.toString()).toList() ?? [];

    final lessonId =
        '${week}_${normalizedDay}_${time}_${type}_${stableHash32(name)}';
    final zoomUrl = resolveZoomLink(
      zoomLinks,
      lessonId: lessonId,
      week: week,
      day: normalizedDay,
      time: time,
      type: type,
      name: name,
    );

    return KpiLesson(
      id: lessonId,
      name: name,
      type: type,
      time: time,
      endTime: endTime,
      lecturer: lecturer,
      location: location,
      dates: dates,
      week: week,
      day: normalizedDay,
      zoomUrl: zoomUrl,
    );
  }

  /// Get distinct subject names strictly from the active group's schedule.
  /// Does NOT inject arbitrary subjects — strictly reflects the real schedule.
  Future<List<String>> getDistinctSubjects({String? groupId}) async {
    final schedule = await fetchSchedule(groupId: groupId);
    final subjects = schedule
        .map((l) => l.name.trim())
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    subjects.sort(compareUk);
    return subjects;
  }

  /// Fine-grained Zoom link key builders
  /// Teachers for a narrow card: "Іванюк Олена Володимирівна" gives
  /// "Іванюк О. В."; of several teachers only the surnames stay.
  static String shortTeachers(String text) {
    final names = [
      for (final n in text.split(' / '))
        if (n.trim().isNotEmpty) n.trim().split(RegExp(r'\s+')),
    ];
    // Only a plain full name is cut: a title or initials stay as they are.
    bool full(List<String> w) =>
        w.length == 3 && w.every((x) => x.length > 2 && !x.contains('.'));
    return [
      for (final w in names)
        if (!full(w))
          w.join(' ')
        else if (names.length > 1)
          w.first
        else
          '${w[0]} ${w[1][0]}. ${w[2][0]}.',
    ].join(' / ');
  }

  static String buildExactLessonKey({
    required int week,
    required String day,
    required String time,
    required String name,
  }) {
    final normDay = normalizeDayName(day).toUpperCase();
    final normTime = time.trim();
    return 'exact_w${week}_${normDay}_${normTime}_${name.trim()}';
  }

  static String buildLessonIdKey(String lessonId) {
    return 'id_$lessonId';
  }

  static String buildLessonKey({
    required int week,
    required String day,
    required String type,
    required String name,
  }) {
    final normDay = normalizeDayName(day).toUpperCase();
    return 'w${week}_${normDay}_${type.trim().toUpperCase()}_${name.trim()}';
  }

  static String buildWeekTypeKey({
    required int week,
    required String type,
    required String name,
  }) {
    return 'w${week}_${type.trim().toUpperCase()}_${name.trim()}';
  }

  static String buildTypeKey({required String type, required String name}) {
    return '${type.trim().toUpperCase()}_${name.trim()}';
  }

  static List<String> _typeVariants(String rawType) {
    final upper = rawType.trim().toUpperCase();
    final variants = <String>{upper};
    if (upper.startsWith('ЛЕК')) {
      variants.addAll(['ЛЕК', 'ЛЕКЦІЯ']);
    } else if (upper.startsWith('ПРАК')) {
      variants.addAll(['ПРАК', 'ПРАКТИКА']);
    } else if (upper.startsWith('ЛАБ')) {
      variants.addAll(['ЛАБ', 'ЛАБОРАТОРНА']);
    }
    return variants.toList();
  }

  static String? resolveZoomLink(
    Map<String, String> zoomLinks, {
    String? lessonId,
    required int week,
    required String day,
    String? time,
    required String type,
    required String name,
  }) {
    final cleanName = name.trim();
    final types = _typeVariants(type);

    // 0a. Top priority: exact lesson ID (e.g. '2_Чт_10:25:00_Лек_...' or 'id_2_Чт_...')
    if (lessonId != null && lessonId.isNotEmpty) {
      if (zoomLinks.containsKey(lessonId)) {
        final val = zoomLinks[lessonId]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
      final prefixed = buildLessonIdKey(lessonId);
      if (zoomLinks.containsKey(prefixed)) {
        final val = zoomLinks[prefixed]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
    }

    // 0b. Exact lesson time key: week + day + specific time + name
    if (time != null && time.trim().isNotEmpty) {
      final exactKey = buildExactLessonKey(
        week: week,
        day: day,
        time: time,
        name: cleanName,
      );
      if (zoomLinks.containsKey(exactKey)) {
        final val = zoomLinks[exactKey]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
      final shortTime = time.length >= 5 ? time.substring(0, 5) : time;
      if (shortTime != time) {
        final exactShort = buildExactLessonKey(
          week: week,
          day: day,
          time: shortTime,
          name: cleanName,
        );
        if (zoomLinks.containsKey(exactShort)) {
          final val = zoomLinks[exactShort]!.trim();
          if (val == '__NONE__' || val.isEmpty) return null;
          return val;
        }
      }
    }

    // 1. Day + Type + Name (w{week}_{normDay}_{type}_{name}); 'ALL' = a
    // link for every class type of that subject on that day.
    for (final t in [...types, 'ALL']) {
      final k1 = buildLessonKey(week: week, day: day, type: t, name: cleanName);
      if (zoomLinks.containsKey(k1)) {
        final val = zoomLinks[k1]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
    }

    // 2. Week + Type + Name (w{week}_{type}_{name})
    for (final t in types) {
      final k2 = buildWeekTypeKey(week: week, type: t, name: cleanName);
      if (zoomLinks.containsKey(k2)) {
        final val = zoomLinks[k2]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
    }

    // 2b. Week + Name, any class type (w{week}_{name}): what Settings saves
    // for "week N, any day, all types".
    final weekOnlyKey = 'w${week}_$cleanName';
    if (zoomLinks.containsKey(weekOnlyKey)) {
      final val = zoomLinks[weekOnlyKey]!.trim();
      if (val == '__NONE__' || val.isEmpty) return null;
      return val;
    }

    // 3. Type + Name across both weeks
    for (final t in types) {
      final k3 = buildTypeKey(type: t, name: cleanName);
      if (zoomLinks.containsKey(k3)) {
        final val = zoomLinks[k3]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
    }

    // 4. Fallback subject name
    if (zoomLinks.containsKey(cleanName)) {
      final val = zoomLinks[cleanName]!.trim();
      if (val == '__NONE__' || val.isEmpty) return null;
      return val;
    }

    return null;
  }

  String? _lastZoomRaw;
  Map<String, String> _lastZoomMap = const {};

  /// Zoom links map management
  Future<Map<String, String>> getZoomLinks() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString(zoomLinksKey);
    if (jsonStr == null) {
      _lastZoomRaw = null;
      _lastZoomMap = const {};
      return {};
    }
    if (_lastZoomRaw == jsonStr) return Map.of(_lastZoomMap);
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final parsed = decoded.map((k, v) => MapEntry(k, v.toString()));
      _lastZoomRaw = jsonStr;
      _lastZoomMap = parsed;
      return Map.of(parsed);
    } catch (_) {
      return {};
    }
  }

  Future<void> saveZoomLink(String subjectName, String url) async {
    await saveZoomLinkKey(subjectName, url);
  }

  Future<void> saveZoomLinkKey(String key, String url) =>
      saveZoomLinkBatch({key: url});

  /// Several link changes in one read, one write and one screen update (a
  /// link dialog changes up to eight keys). An empty value removes a key.
  /// The entries apply in order: a later one wins over an earlier one.
  Future<void> saveZoomLinkBatch(Map<String, String> updates) async {
    if (updates.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(zoomLinksKey);
    final current = await getZoomLinks();
    // Unreadable links: keep the text before this write replaces it.
    if (raw != null && current.isEmpty) {
      try {
        jsonDecode(raw);
      } catch (_) {
        await keepCorruptCopy(prefs, zoomLinksKey, raw);
      }
    }
    for (final e in updates.entries) {
      if (e.value.trim().isEmpty) {
        current.remove(e.key);
      } else {
        current[e.key] = e.value.trim();
      }
    }
    await prefs.setString(zoomLinksKey, jsonEncode(current));
    notifyListeners();
  }

  /// Determine if a lesson is ongoing right now
  bool isLessonActive(KpiLesson lesson, DateTime now, int currentWeekNumber) {
    if (lesson.week != currentWeekNumber) return false;
    if (lesson.dates.isNotEmpty &&
        !lesson.dates.contains(LogicalDateHelper.formatKey(now))) {
      return false;
    }

    final currentDayAbbr = _getDayAbbreviation(now.weekday);
    if (normalizeDayName(lesson.day).toUpperCase() !=
        currentDayAbbr.toUpperCase()) {
      return false;
    }

    // "08:30:00" or "08:30": the shared time helpers (no parse that can
    // throw; a broken time is simply not "now").
    String hm(String t) => t.length >= 5 ? t.substring(0, 5) : t;
    final start = parseHhmm(hm(lesson.time));
    final end = parseHhmm(hm(lesson.endTime));
    if (start == null || end == null) return false;
    return isNowInSlot(now.hour * 60 + now.minute, start, end);
  }

  int? _apiCurrentWeek;

  /// Monday of the calendar week that [_apiCurrentWeek] belongs to.
  DateTime? _apiWeekMonday;

  void _setApiWeek(int week, DateTime monday) {
    _apiCurrentWeek = week;
    _apiWeekMonday = monday;
  }

  /// Tests: set or clear (null) the week the KPI API reported.
  @visibleForTesting
  void debugSetApiWeek(int? week, DateTime monday) {
    _apiCurrentWeek = week;
    _apiWeekMonday = week == null ? null : monday;
  }

  static const String _currentWeekApiUrl =
      'https://api.campus.kpi.ua/time/current';
  static const String _cachedWeekNumberKey =
      'kpi_current_week_number_cached_v1';

  static DateTime? _readCachedWeekDay(SharedPreferences prefs) {
    final dayStr = prefs.getString('${_cachedWeekNumberKey}_day');
    final parsed = dayStr != null ? LogicalDateHelper.parseStrict(dayStr) : null;
    if (parsed != null) return parsed;
    final atMs = prefs.getInt('${_cachedWeekNumberKey}_at');
    return atMs != null ? DateTime.fromMillisecondsSinceEpoch(atMs) : null;
  }

  /// Fetches authoritative current week (1 or 2) from official KPI Campus API (`/time/current`)
  /// with automated in-memory and SharedPreferences caching and fallback to semester calculation.
  Future<int> fetchCurrentWeekNumber({bool forceRefresh = false}) async {
    // The calendar day, as getCurrentWeekNumber: classes change at 00:00,
    // so Monday 01:00 is already the new week.
    final now = LogicalDateHelper.currentCalendarDate();
    final thisMonday = LogicalDateHelper.mondayOf(now);
    if (!forceRefresh) {
      // The number changes once a week: an answer from this week is enough,
      // also one saved before the app restarted.
      if (_apiCurrentWeek != null && _apiWeekMonday == thisMonday) {
        return _apiCurrentWeek!;
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getInt(_cachedWeekNumberKey);
        final savedDay = _readCachedWeekDay(prefs);
        if ((cached == 1 || cached == 2) &&
            savedDay != null &&
            LogicalDateHelper.mondayOf(savedDay) == thisMonday) {
          _setApiWeek(cached!, thisMonday);
          return cached;
        }
      } catch (_) {}
    }

    try {
      // Shared: screens and the widget ask for the week at the same moment.
      final response = await _sharedGet(
        Uri.parse(_currentWeekApiUrl),
        force: forceRefresh,
      ).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded.containsKey('currentWeek')) {
          final w = decoded['currentWeek'];
          if (w is int && (w == 1 || w == 2)) {
            final changed = getCurrentWeekNumber(now) != w;
            _setApiWeek(w, thisMonday);
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setInt(_cachedWeekNumberKey, w);
              await prefs.setString(
                '${_cachedWeekNumberKey}_day',
                LogicalDateHelper.formatKey(now),
              );
              await prefs.remove('${_cachedWeekNumberKey}_at');
            } catch (_) {}
            // Screens and cloud sync listen: only a real change matters.
            if (changed) notifyListeners();
            return w;
          }
        }
      }
    } catch (e) {
      ErrorLog.note('KPI TIME CURRENT API', e);
    }

    // Fallback 1: SharedPreferences cache (bounded to 21 days so it never
    // extrapolates across semester breaks).
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getInt(_cachedWeekNumberKey);
      final savedDay = _readCachedWeekDay(prefs);
      if (cached != null && (cached == 1 || cached == 2) && savedDay != null) {
        final savedMonday = LogicalDateHelper.mondayOf(savedDay);
        if (LogicalDateHelper.daysBetween(savedMonday, thisMonday).abs() <= 21) {
          _setApiWeek(cached, savedMonday);
          return getCurrentWeekNumber(now);
        }
      }
    } catch (_) {}

    // Fallback 2: Mathematical semester calculation
    return getCurrentWeekNumber(now);
  }

  /// The calendar day changed (00:00) while the app was open: the class
  /// screens and the widget show the new day.
  void calendarDayChanged() => notifyListeners();

  /// The semester week (1 or 2) on the calendar day [date], today by default.
  /// Counted from a week the KPI API gave, else by the semester formula.
  int getCurrentWeekNumber([DateTime? date]) {
    final target = date ?? LogicalDateHelper.currentCalendarDate();
    final api = _apiCurrentWeek, apiMonday = _apiWeekMonday;
    if (api != null && apiMonday != null) {
      final days = LogicalDateHelper.daysBetween(
        apiMonday,
        LogicalDateHelper.mondayOf(target),
      );
      if (days.abs() <= 21) {
        final weeks = days ~/ 7;
        return weeks.isOdd ? (api == 1 ? 2 : 1) : api;
      }
    }
    return semesterWeekNumber(target);
  }

  static DateTime _semesterAnchorMonday(DateTime d) {
    final firstClassDay = d.weekday >= DateTime.saturday
        ? LogicalDateHelper.addDays(d, 8 - d.weekday)
        : d;
    return LogicalDateHelper.mondayOf(firstClassDay);
  }

  /// Week 1 or 2 from the semester start (no API data).
  static int semesterWeekNumber(DateTime target) {
    // Normalize to Monday first so a week straddling Jan 31 / Feb 1 never
    // flips parity mid-week, and roll weekend semester starts to next Monday.
    final monday = LogicalDateHelper.mondayOf(target);
    final DateTime semesterStart;
    if (monday.month >= 8) {
      semesterStart = _semesterAnchorMonday(DateTime(monday.year, 9, 1));
    } else if (monday.month == 1) {
      // January belongs to the autumn semester that began last year.
      semesterStart = _semesterAnchorMonday(DateTime(monday.year - 1, 9, 1));
    } else {
      semesterStart = _semesterAnchorMonday(DateTime(monday.year, 2, 9));
    }

    // Days before the start (early February, late August) count back from
    // it: the week before week 1 is week 2, so two weeks in a row are never
    // both week 1 (2 and 9 Feb 2026 were). Dart's % is never negative.
    final diffDays = LogicalDateHelper.daysBetween(semesterStart, monday);
    final weekIndex = (diffDays / 7).floor();
    return (weekIndex % 2 == 0) ? 1 : 2;
  }

  String _getDayAbbreviation(int weekday) => DateNames.kpiDayKey(weekday);

  static final Map<String, Object?> _seedJson = {};

  /// Returns complete real offline schedule for МА-61 (6341) or МА-62 (6342)
  Future<List<KpiLesson>> _getSeedSchedule(
    Map<String, String> zoomLinks, {
    String groupId = '',
  }) async {
    // The built-in copies exist only for МА-61 and МА-62; another group gets
    // nothing rather than a wrong schedule. They are app assets
    // (assets/kpi/), copied from api.campus.kpi.ua.
    final id = groupId.trim();
    if (id != '6341' && id != '6342') return [];
    try {
      // Decoded once: offline, every schedule read came here and decoded
      // the asset again (and the same object lets the parse cache hit).
      final decoded = _seedJson[id] ??= jsonDecode(await rootBundle.loadString(
        id == '6341'
            ? 'assets/kpi/ma61_6341.json'
            : 'assets/kpi/ma62_6342.json',
      ));
      return _parseKpiJson(decoded, zoomLinks);
    } catch (e) {
      ErrorLog.note('KPI SEED PARSE', e);
      return [];
    }
  }
}

String kpiFailureReason() => KpiScheduleService().refusedByKpi
    ? tr('КПІ закрив доступ до розкладу для застосунків',
        'KPI closed the schedule for apps')
    : tr('КПІ не віддає розклад або немає інтернету',
        'KPI does not give the schedule or there is no internet');
