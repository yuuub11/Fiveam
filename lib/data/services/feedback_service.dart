import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/utils/error_log.dart';

/// Bug reports and suggestions go to the author by email. No server: the
/// user's mail app opens with the text, the app version and the device.
class FeedbackService {
  FeedbackService._();

  static const String email = 'arsenholo9@gmail.com';
  static const String telegram = 'yuuub1';
  static const String telegramUrl = 'https://t.me/$telegram';
  /// From the build (flutter passes the pubspec version as these
  /// dart-defines); the defaults are the pubspec values for other runs.
  static const String appVersion = 'Fiveam v'
      '${String.fromEnvironment('FLUTTER_BUILD_NAME', defaultValue: '1.0.0')}'
      ' · build '
      '${String.fromEnvironment('FLUTTER_BUILD_NUMBER', defaultValue: '1')}';

  /// Longest message the form accepts (mail apps cut very long links).
  static const int maxLength = 2000;

  /// Ratings go from 1 to this many stars.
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

  /// Windows 11 still reports "Windows 10" in its product name; the build
  /// number tells them apart (Windows 11 starts at build 22000).
  /// '"Windows 10 Home" 10.0 (Build 26300)' -> 'Windows 11 Home (build 26300)'.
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

  /// Windows opens a mailto: link of about 2 000 characters at most, and
  /// one Cyrillic letter takes 6 when encoded: the body is cut to fit.
  static const int windowsMaxUrl = 2000;

  /// Tests set it to check both cases on any machine (null: the real OS).
  @visibleForTesting
  static bool? windowsLimitForTest;

  /// [tail] (errors, version, system) is kept whole; [body] is cut to fit.
  static Uri _mail(String subject, String body, String tail) {
    // Uri(queryParameters:) encodes spaces as "+", which mail apps show
    // literally; encode the query by hand with %20.
    String build(String b) => 'mailto:$email?subject=${Uri.encodeComponent(subject)}'
        '&body=${Uri.encodeComponent(b)}';
    var url = build('$body$tail');
    var windows = false;
    try {
      windows = windowsLimitForTest ?? (!kIsWeb && Platform.isWindows);
    } catch (_) {}
    if (windows && url.length > windowsMaxUrl) {
      var keep = body.length;
      while (keep > 0 && url.length > windowsMaxUrl) {
        keep = (keep * 0.9).floor();
        url = build('${body.substring(0, keep)}…$tail');
      }
      // A very long tail alone: the first error lines matter most.
      var left = tail.length;
      while (left > 0 && url.length > windowsMaxUrl) {
        left = (left * 0.9).floor();
        url = build('…${tail.substring(0, left)}');
      }
    }
    return Uri.parse(url);
  }

  /// A letter to the author: subject "Fiveam: report", the app version and
  /// the system already filled in.
  static Uri contactUri({String? platform}) =>
      _mail('Fiveam: report', '', _footer(platform));

  /// A mailto: link with the subject and the body. [text] is cut to
  /// [maxLength]; [rating] (1..10) is for 'rating'.
  static Uri mailUri({
    required String kind,
    required String text,
    int? rating,
    String? platform,
  }) {
    var body = text.trim();
    if (body.length > maxLength) body = body.substring(0, maxLength);
    if (kind == 'rating') {
      final r = (rating ?? 0).clamp(1, maxRating);
      final head = 'Rating: $r/$maxRating';
      return _mail('Fiveam: rating $r/$maxRating',
          body.isEmpty ? head : '$head\n\n$body', _footer(platform));
    }
    final subject = kind == 'bug' ? 'Fiveam: bug report' : 'Fiveam: suggestion';
    return _mail(subject, body, tailOf(kind, platform: platform));
  }

  /// What the app adds after the user's text. A bug report carries the last
  /// app errors (type and code line only, no user text): the user sees them
  /// before sending.
  static String tailOf(String kind, {String? platform}) {
    final errors = kind == 'bug' && ErrorLog.entries.isNotEmpty
        ? '\n\nErrors:\n${ErrorLog.forLetter(5).join('\n')}'
        : '';
    return '$errors${_footer(platform)}';
  }
}

/// Asks once, after a few days of use, to rate the app.
class RatingPrompt {
  RatingPrompt._();

  static const _firstKey = 'rating_first_open_v1';
  static const _launchesKey = 'rating_launches_v1';
  static const _askedKey = 'rating_asked_v1';

  /// Days of use and app starts before the question.
  static const minDays = 3;
  static const minLaunches = 5;

  /// Counts this start; true when the question is due. Only [markAsked] marks
  /// it, so a start that ends before the question does not lose it.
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

  /// The question is on screen now: it never comes again.
  static Future<void> markAsked() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_askedKey, true);
  }
}
