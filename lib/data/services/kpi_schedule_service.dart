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
import 'kpi_site_page.dart';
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

  static Map<String, Object?> customExamsByGroup(SharedPreferences p) => {
        for (final k in p.getKeys())
          if (k.startsWith(_customExamsKeyPrefix))
            k.substring(_customExamsKeyPrefix.length): _examsById(
              p.getString(k),
            ),
      };

  static Map<String, Object?> _examsById(String? raw) {
    try {
      final list = jsonDecode(raw ?? '[]');
      return {
        if (list is List)
          for (final e in list)
            if (e is Map && e['id'] != null) '${e['id']}': e,
      };
    } on FormatException catch (e) {
      ErrorLog.note('KPI CUSTOM EXAMS SYNC', e);
      return const {};
    }
  }

  static Future<void> saveCustomExamsByGroup(
    SharedPreferences p,
    Map<dynamic, dynamic> byGroup,
  ) async {
    for (final e in byGroup.entries) {
      final exams = e.value;
      if (exams is! Map) continue;
      await p.setString(
        '$_customExamsKeyPrefix${e.key}',
        jsonEncode(exams.values.toList()),
      );
    }
  }

  static String customExamsKey(String groupId) =>
      groupId.trim().isEmpty ? '' : '$_customExamsKeyPrefix${groupId.trim()}';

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

  static String pairEndTime(String time) {
    final known = _pairEndTimes[time];
    if (known != null) return known;
    final start = parseHhmm(time.length >= 5 ? time.substring(0, 5) : time);
    if (start == null) return '10:05:00';
    return '${hhmmFromMinutes((start + 95) % 1440)}:00';
  }

  List<KpiGroupInfo>? _cachedDirectoryGroups;

  final Map<String, Future<http.Response>> _requests = {};

  late final http.Client _defaultHttp = http.Client();
  http.Client get _http => httpForTest ?? _defaultHttp;

  @visibleForTesting
  static http.Client? httpForTest;

  Future<http.Response> _sharedGet(Uri uri, {bool force = false}) {
    final key = uri.toString();
    final have = _requests[key];
    if (have != null) return have;
    final failed = _failedAt;
    if (!force &&
        failed != null &&
        !olderThan(failed, _failureBackoff)) {
      return Future.error(
        TimeoutException('KPI server failed recently, not asked again'),
      );
    }
    if (ourSite != null) {
      return _requests[key] = _throughOurSite(uri).whenComplete(() {
        _requests.remove(key);
      });
    }
    final request = _http
        .get(uri, headers: kpiHeaders)
        .timeout(const Duration(seconds: 8))
        .then(
          (r) async {
            _failedAt = r.statusCode >= 500 ? DateTime.now() : null;
            final refused = r.statusCode == 401 || r.statusCode == 403;
            final fromSite = refused ? await _fromSite(uri) : null;
            _refused = refused && fromSite == null;
            return fromSite ?? r;
          },
          onError: (Object e) {
            _failedAt = DateTime.now();
            _refused = false;
            throw e;
          },
        );
    return _requests[key] = request.whenComplete(() {
      _requests.remove(key);
    });
  }

  @visibleForTesting
  static Uri? ourSite = kIsWeb ? Uri.base : null;

  Future<http.Response> _throughOurSite(Uri api) async {
    final found = await _fromSite(api);
    _refused = false;
    return found ??
        (throw http.ClientException('KPI schedule is not available', api));
  }

  final Map<Uri, Future<String?>> _sitePages = {};

  Future<String?> _sitePage(Uri page) =>
      _sitePages[page] ??= _loadSitePage(page).whenComplete(() {
        _sitePages.remove(page);
      });

  Future<String?> _loadSitePage(Uri page) async {
    final site = ourSite;
    try {
      final r = await _http
          .get(site == null ? page : KpiSitePage.throughOurSite(page, site),
              headers: {...kpiHeaders, 'Accept': 'text/html'})
          .timeout(const Duration(seconds: 12));
      final loaded = r.statusCode == 200;
      if (site != null) _failedAt = loaded ? null : DateTime.now();
      return loaded ? utf8.decode(r.bodyBytes) : null;
    } catch (e, st) {
      if (site != null) _failedAt = DateTime.now();
      ErrorLog.note('KPI SITE PAGE', e, st);
      return null;
    }
  }

  Future<http.Response?> _fromSite(Uri api) async {
    final groupId =
        api.queryParameters['groupId'] ??
        SettingsService().cachedSettings.groupId;
    final address = '${api.origin}${api.path}';
    final needsGroup =
        address != _groupsUrl && address != _currentWeekApiUrl;
    if (needsGroup && groupId.isEmpty) return null;
    final html = await _sitePage(switch (address) {
      _groupsUrl => KpiSitePage.lessonsPage(),
      _examsBaseUrl => KpiSitePage.examsPage(groupId),
      _ => KpiSitePage.lessonsPage(groupId.isEmpty ? null : groupId),
    });
    if (html == null) return null;
    try {
      final Object? found = switch (address) {
        _groupsUrl => KpiSitePage.groups(html),
        _examsBaseUrl => KpiSitePage.exams(html),
        _currentWeekApiUrl => KpiSitePage.currentTime(html),
        _ => KpiSitePage.lessons(html, groupId),
      };
      if (found != null) {
        return http.Response.bytes(
          utf8.encode(jsonEncode(found)),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      throw const FormatException('the page has no expected data');
    } catch (e, st) {
      ErrorLog.note('KPI SITE PAGE', e, st);
      return null;
    }
  }

  bool get refusedByKpi => _refused;
  bool _refused = false;

  DateTime? _failedAt;
  static const Duration _failureBackoff = Duration(minutes: 2);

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
    } catch (e, st) {
      ErrorLog.note('KPI COPY', e, st);
    }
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
    await RecordStore.removeTexts(
      (k) =>
          k.startsWith(_cacheKeyPrefix) || k.startsWith(_examsCacheKeyPrefix),
    );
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

  static String normalizeGroupCode(String input) {
    var s = input.trim().toUpperCase();
    s = s.replaceAll(_sepRe, '-');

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

  Future<KpiGroupInfo?> resolveGroupInput(String input) async {
    final raw = input.trim();
    if (raw.isEmpty) return null;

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
      for (final entry in builtInGroups.values) {
        if (entry.groupId == extractedGroupId) {
          return entry;
        }
      }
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

    final normalizedCode = normalizeGroupCode(raw);

    final directoryGroups = await fetchAvailableGroups();
    for (final g in directoryGroups) {
      if (normalizeGroupCode(g.groupCode) == normalizedCode) {
        return g;
      }
    }

    if (builtInGroups.containsKey(normalizedCode)) {
      return builtInGroups[normalizedCode];
    }

    return null;
  }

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
        } catch (e, st) {
          ErrorLog.note('KPI COPY', e, st);
        }
      }
    }

    try {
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
    } catch (e, st) {
      ErrorLog.note('KPI COPY', e, st);
    }

    _groupsFailed = true;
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
        return hour < 19 ? 6 : 7;
    }
  }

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

  void changedElsewhere() => notifyListeners();

  final Map<String, DateTime> _failedFetchAt = {};

  final Set<String> _serverFailed = {};

  final Set<String> _missing = {};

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

  bool examsMissing(String groupId) =>
      _missing.contains(examsCacheKey(groupId.trim()));

  bool get groupsRequestFailed => _groupsFailed;
  bool _groupsFailed = false;

  void _setAnswered(String cacheKey) {
    _serverFailed.remove(cacheKey);
    _missing.remove(cacheKey);
    _copies.remove(cacheKey);
  }

  static bool _isScheduleBody(dynamic decoded) =>
      decoded is Map &&
      (decoded['scheduleFirstWeek'] is List ||
          decoded['scheduleSecondWeek'] is List);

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
        } catch (e, st) {
          ErrorLog.note('KPI COPY', e, st);
        }
      }
    }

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
      }
      if (answered) {
        _setAnswered(cacheKey);
      } else {
        _serverFailed.add(cacheKey);
      }
    }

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
      } catch (e, st) {
        ErrorLog.note('KPI COPY', e, st);
      }
    }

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

  static List<String> splitLecturers(String? lecturer) => [
    for (final p in (lecturer ?? '').split(' / '))
      if (p.trim().isNotEmpty) p.trim(),
  ];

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
      final lessons = decodeEach(
        decoded,
        KpiLesson.fromMap,
        onSkip: (e) => ErrorLog.note('KPI CUSTOM LESSONS: skipped', e),
      );
      final resolved = lessons.map((rawLesson) {
        final normalizedDay = normalizeDayName(rawLesson.day);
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
    if (bad) {
      try {
        await keepCorruptCopy(prefs, customLessonsKey, raw);
      } catch (e, st) {
        ErrorLog.note('KPI COPY', e, st);
      }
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
      _decoded.remove(cKey);
      _decoded.remove(eKey);
      _copies.remove(cKey);
      _copies.remove(eKey);
    }
    notifyListeners();
  }

  Future<List<KpiExam>> getCustomExams({String? groupId}) async {
    final effectiveGroupId = groupId?.trim().isNotEmpty == true
        ? groupId!.trim()
        : SettingsService().cachedSettings.groupId.trim();
    if (effectiveGroupId.isEmpty) return [];
    final prefs = await SharedPreferences.getInstance();
    final key = customExamsKey(effectiveGroupId);
    final jsonStr = prefs.getString(key);
    if (jsonStr == null || jsonStr.trim().isEmpty) return [];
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
    unawaited(GoogleCalendarService().deleteExamEvent(examId));
  }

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
          return _mergeExams(parsed, customExams);
        } catch (e, st) {
          ErrorLog.note('KPI COPY', e, st);
        }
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
    final cachedJson = await RecordStore.readText(cacheKey);
    if (cachedJson != null && cachedJson.trim().isNotEmpty) {
      try {
        final parsed = _parseExamsJson(
          _decode(cacheKey, cachedJson),
          zoomLinks,
        );
        hasCopy = true;
        _missing.remove(cacheKey);
        _setCopy(prefs, cacheKey);
        if (parsed.isNotEmpty) {
          return _mergeExams(parsed, customExams);
        }
      } catch (e, st) {
        ErrorLog.note('KPI COPY', e, st);
      }
    }

    if (!hasCopy) _missing.add(cacheKey);

    if (customExams.isNotEmpty) {
      return customExams..sort(compareExams);
    }

    return [];
  }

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
      final parsedDate = LogicalDateHelper.parseStrict(dateStr)?.toLocal();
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

  List<KpiLesson> parseKpiJson(
    dynamic json, [
    Map<String, String> zoomLinks = const {},
  ]) {
    return _parseKpiJson(json, zoomLinks);
  }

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

  static String shortTeachers(String text) {
    final names = [
      for (final n in text.split(' / '))
        if (n.trim().isNotEmpty) n.trim().split(RegExp(r'\s+')),
    ];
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

    for (final t in [...types, 'ALL']) {
      final k1 = buildLessonKey(week: week, day: day, type: t, name: cleanName);
      if (zoomLinks.containsKey(k1)) {
        final val = zoomLinks[k1]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
    }

    for (final t in types) {
      final k2 = buildWeekTypeKey(week: week, type: t, name: cleanName);
      if (zoomLinks.containsKey(k2)) {
        final val = zoomLinks[k2]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
    }

    final weekOnlyKey = 'w${week}_$cleanName';
    if (zoomLinks.containsKey(weekOnlyKey)) {
      final val = zoomLinks[weekOnlyKey]!.trim();
      if (val == '__NONE__' || val.isEmpty) return null;
      return val;
    }

    for (final t in types) {
      final k3 = buildTypeKey(type: t, name: cleanName);
      if (zoomLinks.containsKey(k3)) {
        final val = zoomLinks[k3]!.trim();
        if (val == '__NONE__' || val.isEmpty) return null;
        return val;
      }
    }

    if (zoomLinks.containsKey(cleanName)) {
      final val = zoomLinks[cleanName]!.trim();
      if (val == '__NONE__' || val.isEmpty) return null;
      return val;
    }

    return null;
  }

  String? _lastZoomRaw;
  Map<String, String> _lastZoomMap = const {};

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

  Future<void> saveZoomLinkBatch(Map<String, String> updates) async {
    if (updates.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(zoomLinksKey);
    final current = await getZoomLinks();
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

    String hm(String t) => t.length >= 5 ? t.substring(0, 5) : t;
    final start = parseHhmm(hm(lesson.time));
    final end = parseHhmm(hm(lesson.endTime));
    if (start == null || end == null) return false;
    return isNowInSlot(now.hour * 60 + now.minute, start, end);
  }

  int? _apiCurrentWeek;

  DateTime? _apiWeekMonday;

  void _setApiWeek(int week, DateTime monday) {
    _apiCurrentWeek = week;
    _apiWeekMonday = monday;
  }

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

  Future<int> fetchCurrentWeekNumber({bool forceRefresh = false}) async {
    final now = LogicalDateHelper.currentCalendarDate();
    final thisMonday = LogicalDateHelper.mondayOf(now);
    if (!forceRefresh) {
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
      } catch (e, st) {
        ErrorLog.note('KPI COPY', e, st);
      }
    }

    try {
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
            } catch (e, st) {
              ErrorLog.note('KPI COPY', e, st);
            }
            if (changed) notifyListeners();
            return w;
          }
        }
      }
    } catch (e) {
      ErrorLog.note('KPI TIME CURRENT API', e);
    }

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
    } catch (e, st) {
      ErrorLog.note('KPI COPY', e, st);
    }

    return getCurrentWeekNumber(now);
  }

  void calendarDayChanged() => notifyListeners();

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

  static int semesterWeekNumber(DateTime target) {
    final monday = LogicalDateHelper.mondayOf(target);
    final DateTime semesterStart;
    if (monday.month >= 8) {
      semesterStart = _semesterAnchorMonday(DateTime(monday.year, 9, 1));
    } else if (monday.month == 1) {
      semesterStart = _semesterAnchorMonday(DateTime(monday.year - 1, 9, 1));
    } else {
      semesterStart = _semesterAnchorMonday(DateTime(monday.year, 2, 9));
    }

    final diffDays = LogicalDateHelper.daysBetween(semesterStart, monday);
    final weekIndex = (diffDays / 7).floor();
    return (weekIndex % 2 == 0) ? 1 : 2;
  }

  String _getDayAbbreviation(int weekday) => DateNames.kpiDayKey(weekday);

  static final Map<String, Object?> _seedJson = {};

  Future<List<KpiLesson>> _getSeedSchedule(
    Map<String, String> zoomLinks, {
    String groupId = '',
  }) async {
    final id = groupId.trim();
    if (id != '6341' && id != '6342') return [];
    try {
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
