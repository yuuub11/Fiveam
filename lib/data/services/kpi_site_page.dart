import 'dart:convert';

class KpiSitePage {
  static const String host = 'schedule.kpi.ua';

  static Uri lessonsPage([String? groupId]) =>
      Uri.https(host, '/', groupId == null ? null : {'groupId': groupId});

  static Uri examsPage(String groupId) =>
      Uri.https(host, '/sessions', {'groupId': groupId});

  static Uri throughOurSite(Uri page, Uri ourSite) => ourSite.resolveUri(
    Uri(
      path: page.path == '/sessions' ? '/kpi/exams' : '/kpi/lessons',
      queryParameters: page.hasQuery ? page.queryParameters : null,
    ),
  );

  static final RegExp _dataChunk = RegExp(
    r'self\.__next_f\.push\((\[.*?\])\)</script>',
    dotAll: true,
  );

  static String _data(String html) {
    final out = StringBuffer();
    for (final m in _dataChunk.allMatches(html)) {
      try {
        final chunk = jsonDecode(m.group(1)!);
        if (chunk is List && chunk.length > 1 && chunk[1] is String) {
          out.write(chunk[1]);
        }
      } catch (_) {
        continue;
      }
    }
    return out.toString();
  }

  static Object? _valueOf(String data, String key) {
    final mark = '"$key":';
    var searchFrom = 0;
    while (searchFrom < data.length) {
      final at = data.indexOf(mark, searchFrom);
      if (at < 0) return null;
      final start = at + mark.length;
      searchFrom = start;
      if (start >= data.length) return null;
      final first = data[start];
      if (first != '{' && first != '[') continue;
      var depth = 0;
      var inText = false;
      for (var i = start; i < data.length; i++) {
        final c = data[i];
        if (inText) {
          if (c == r'\') {
            i++;
          } else if (c == '"') {
            inText = false;
          }
        } else if (c == '"') {
          inText = true;
        } else if (c == '{' || c == '[') {
          depth++;
        } else if (c == '}' || c == ']') {
          depth--;
          if (depth == 0) {
            try {
              return jsonDecode(data.substring(start, i + 1));
            } catch (_) {
              break;
            }
          }
        }
      }
    }
    return null;
  }

  static Map<String, dynamic>? lessons(String html, String groupId) {
    final found = _valueOf(_data(html), 'schedule');
    if (found is! Map<String, dynamic>) return null;
    final complete =
        found['groupCode'].toString() == groupId &&
        found['scheduleFirstWeek'] is List &&
        found['scheduleSecondWeek'] is List;
    return complete ? found : null;
  }

  static Map<String, dynamic>? currentTime(String html) {
    final found = _valueOf(_data(html), 'currentTime');
    return found is Map<String, dynamic> ? found : null;
  }

  static List<Map<String, dynamic>>? groups(String html) {
    final found = _valueOf(_data(html), 'groups');
    if (found is! List || found.isEmpty) return null;
    return [
      for (final g in found.whereType<Map<String, dynamic>>())
        {...g, 'name': _withoutFaculty('${g['name']}', '${g['faculty']}')},
    ];
  }

  static String _withoutFaculty(String name, String faculty) {
    final tail = ' ($faculty)';
    return name.endsWith(tail)
        ? name.substring(0, name.length - tail.length)
        : name;
  }

  static final RegExp _examId = RegExp(
    r'\["\$","div","([0-9a-f]{8}-[0-9a-f-]{27})",\{',
  );
  static final RegExp _examDay = RegExp(
    r'<span[^>]*>(\d{4})</span><span[^>]*>(\d{1,2}) ([A-Za-z]+)</span>',
  );
  static final RegExp _examCard = RegExp(
    r'<div[^>]*>([^<>]+)</div>'
    r'<div[^>]*><svg(?:(?!</svg>).)*</svg>(\d{1,2}:\d{2})</div>'
    r'<div[^>]*><svg(?:(?!</svg>).)*</svg>([^<>]*)</div>'
    r'<div[^>]*><svg(?:(?!</svg>).)*</svg>([^<>]*)</div>'
    r'(?:</div>)+(?:<div[^>]*>)+'
    r'<span[^>]*>(\d{4})</span><span[^>]*>(\d{1,2}) ([A-Za-z]+)</span>',
    dotAll: true,
  );
  static const List<String> _months = [
    'january',
    'february',
    'march',
    'april',
    'may',
    'june',
    'july',
    'august',
    'september',
    'october',
    'november',
    'december',
  ];

  static List<Map<String, dynamic>>? exams(String html) {
    final cards = _examCard.allMatches(html).toList();
    if (cards.length != _examDay.allMatches(html).length) return null;
    if (cards.isEmpty) {
      return html.contains('Ще немає актуального розкладу сесії') ? [] : null;
    }
    final ids = [for (final m in _examId.allMatches(_data(html))) m.group(1)!];
    final result = <Map<String, dynamic>>[];
    for (final (i, card) in cards.indexed) {
      final month = _months.indexOf(card.group(7)!.toLowerCase()) + 1;
      if (month == 0) return null;
      result.add({
        if (ids.length == cards.length) 'id': ids[i],
        'subject': _plain(card.group(1)!),
        'date': '${card.group(5)}-${_two('$month')}-${_two(card.group(6)!)}',
        'time': card.group(2)!.padLeft(5, '0'),
        'lecturerName': _plain(card.group(3)!),
        'room': _plain(card.group(4)!),
      });
    }
    return result;
  }

  static String _two(String number) => number.padLeft(2, '0');

  static String _plain(String text) => text
      .replaceAll('&#x27;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&')
      .trim();
}
