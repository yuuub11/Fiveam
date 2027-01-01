import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/utils/error_log.dart';

class FeedbackService {
  FeedbackService._();

  static const String email = 'arsenholo9@gmail.com';
  static const String telegram = 'yuuub1';
  static const String telegramUrl = 'https://t.me/$telegram';
  static const String appVersion = 'Fiveam v'
      '${String.fromEnvironment('FLUTTER_BUILD_NAME', defaultValue: '1.0.0')}'
      ' · build '
      '${String.fromEnvironment('FLUTTER_BUILD_NUMBER', defaultValue: '1')}';

  static const int maxLength = 2000;

  static const maxRating = 10;

  static String platformLine() {
    if (kIsWeb) return 'Web';
    try {
      if (Platform.isWindows) {
        return windowsName(Platform.operatingSystemVersion);
      }
      if (Platform.isAndroid) {
        return 'Android ${Platform.operatingSystemVersion}';
      }
      return '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    } catch (_) {
      return 'unknown';
    }
  }

  static String windowsName(String raw) {
    final build =
        int.tryParse(RegExp(r'Build (\d+)').firstMatch(raw)?.group(1) ?? '');
    var name = RegExp(r'"([^"]+)"').firstMatch(raw)?.group(1) ?? 'Windows';
    if (build != null && build >= 22000 && build < 30000) {
      name = name.replaceFirst('Windows 10', 'Windows 11');
    }
    return build == null ? name : '$name (build $build)';
  }

  static String _footer(String? platform) =>
      '\n\n---\n$appVersion\n${platform ?? platformLine()}';

  static const int windowsMaxUrl = 2000;

  @visibleForTesting
  static bool? windowsLimitForTest;

  static String _safePrefix(String text, int maxUnits) {
    if (maxUnits <= 0) return '';
    if (maxUnits >= text.length) return text;
    var end = maxUnits;
    final lastUnit = text.codeUnitAt(end - 1);
    if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF) {
      end--;
    }
    return text.substring(0, end);
  }

  static Uri _mail(String subject, String body, String tail) {
    String build(String b) => 'mailto:$email?subject=${Uri.encodeComponent(subject)}'
        '&body=${Uri.encodeComponent(b)}';
    var url = build('$body$tail');
    var windows = false;
    try {
      windows = windowsLimitForTest ?? (!kIsWeb && Platform.isWindows);
    } catch (e, st) {
      ErrorLog.note('FEEDBACK MAIL', e, st);
    }
    if (windows && url.length > windowsMaxUrl) {
      var keep = body.length;
      while (keep > 0 && url.length > windowsMaxUrl) {
        keep = (keep * 0.9).floor();
        url = build('${_safePrefix(body, keep)}…$tail');
      }
      var left = tail.length;
      while (left > 0 && url.length > windowsMaxUrl) {
        left = (left * 0.9).floor();
        url = build('…${_safePrefix(tail, left)}');
      }
    }
    return Uri.parse(url);
  }

  static Uri contactUri({String? platform}) =>
      _mail('Fiveam: report', '', _footer(platform));

  static Uri mailUri({
    required String kind,
    required String text,
    int? rating,
    String? platform,
  }) {
    var body = text.trim();
    if (body.length > maxLength) body = _safePrefix(body, maxLength);
    if (kind == 'rating') {
      final r = (rating ?? 0).clamp(1, maxRating);
      final head = 'Rating: $r/$maxRating';
      return _mail('Fiveam: rating $r/$maxRating',
          body.isEmpty ? head : '$head\n\n$body', _footer(platform));
    }
    final subject = kind == 'bug' ? 'Fiveam: bug report' : 'Fiveam: suggestion';
    return _mail(subject, body, tailOf(kind, platform: platform));
  }

  static String tailOf(String kind, {String? platform}) {
    final errors = kind == 'bug' && ErrorLog.entries.isNotEmpty
        ? '\n\nErrors:\n${ErrorLog.forLetter(5).join('\n')}'
        : '';
    return '$errors${_footer(platform)}';
  }
}

class RatingPrompt {
  RatingPrompt._();

  static const _firstKey = 'rating_first_open_v1';
  static const _launchesKey = 'rating_launches_v1';
  static const _askedKey = 'rating_asked_v1';

  static const minDays = 3;
  static const minLaunches = 5;

  static Future<bool> recordLaunchAndCheck({DateTime? now}) async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_askedKey) ?? false) return false;
    final t = now ?? DateTime.now();
    final first = p.getInt(_firstKey);
    if (first == null) {
      await p.setInt(_firstKey, t.millisecondsSinceEpoch);
    }
    final launches = (p.getInt(_launchesKey) ?? 0) + 1;
    await p.setInt(_launchesKey, launches);
    final start =
        DateTime.fromMillisecondsSinceEpoch(first ?? t.millisecondsSinceEpoch);
    final due =
        t.difference(start).inDays >= minDays && launches >= minLaunches;
    return due;
  }

  static Future<void> markAsked() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_askedKey, true);
  }
}
