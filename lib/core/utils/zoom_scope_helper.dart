import '../localization/app_strings.dart';

const Set<String> _safeLessonSchemes = {'http', 'https', 'zoommtg', 'zoomus'};
final RegExp _controlOrSpaceRe = RegExp(r'[\x00-\x20\x7F]');
final RegExp _schemePrefixRe = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');
final RegExp _hostWithPortRe =
    RegExp(r'^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+:\d+(?:[/?#]|$)');

Uri? parseSafeLessonLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || _controlOrSpaceRe.hasMatch(trimmed)) return null;
  if (trimmed.contains('://')) {
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !_safeLessonSchemes.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty) {
      return null;
    }
    return uri;
  }
  if (trimmed.startsWith('/') || trimmed.startsWith(r'\')) return null;
  if (_schemePrefixRe.hasMatch(trimmed) && !_hostWithPortRe.hasMatch(trimmed)) {
    return null;
  }
  final uri = Uri.tryParse('https://$trimmed');
  if (uri == null || uri.host.isEmpty) return null;
  return uri;
}

class ZoomScopeHelper {
  static String formatKeyToLabel(String rawKey) {
    final key = rawKey.trim();
    if (key.isEmpty) return tr('Невідомий предмет', 'Unknown subject');

    if (key.startsWith('exact_w1_') || key.startsWith('exact_w2_')) {
      final weekNum = key.substring(7, 8);
      final rest = key.substring(9);
      final parts = rest.split('_');
      final weekLabel = tr('$weekNum-й тижд', 'Wk $weekNum');

      if (parts.length >= 3) {
        final day = _formatDay(parts[0]);
        final time = parts[1].length >= 5 ? parts[1].substring(0, 5) : parts[1];
        final name = parts.sublist(2).join('_');
        return '$name ($weekLabel, $day, $time - ${tr("окрема пара", "single class")})';
      }
    }

    if (key.startsWith('id_')) {
      return tr('Окремий урок з розкладу', 'Single scheduled class');
    }

    if (key.startsWith('w1_') || key.startsWith('w2_')) {
      final weekNum = key.substring(1, 2);
      final rest = key.substring(3);
      final parts = rest.split('_');
      final weekLabel = tr('$weekNum-й тижд', 'Wk $weekNum');

      if (parts.length >= 3) {
        final day = _formatDay(parts[0]);
        final type = _formatType(parts[1]);
        final name = parts.sublist(2).join('_');
        return '$name ($weekLabel, $day, $type)';
      } else if (parts.length == 2) {
        final type = _formatType(parts[0]);
        final name = parts[1];
        return '$name ($weekLabel, $type)';
      } else {
        return '$rest (${tr("$weekNum-й тиждень", "Week $weekNum")})';
      }
    }

    if (key.contains('_')) {
      final parts = key.split('_');
      final first = parts[0].toUpperCase();
      if (_isKnownType(first)) {
        final type = _formatType(first);
        final name = parts.sublist(1).join('_');
        return '$name ($type, ${tr("всі тижні", "all weeks")})';
      }
    }

    return '$key (${tr("Загальне посилання", "General link")})';
  }

  static bool _isKnownType(String s) {
    final upper = s.toUpperCase();
    return upper.contains('ЛЕК') ||
        upper.contains('ЛАБ') ||
        upper.contains('ПРАК') ||
        upper.contains('СЕМ') ||
        upper.contains('КОЛ');
  }

  static String _formatDay(String raw) {
    final upper = raw.toUpperCase().trim();
    const map = {'ПН': 0, 'ВТ': 1, 'СР': 2, 'ЧТ': 3, 'ПТ': 4, 'СБ': 5, 'НД': 6};
    final idx = map[upper];
    if (idx != null) return AppStrings.weekdaysShort[idx];
    return raw;
  }

  static String _formatType(String raw) {
    final upper = raw.toUpperCase().trim();
    if (upper.contains('ЛЕК')) return tr('Лекція', 'Lecture');
    if (upper.contains('ЛАБ')) return tr('Лабораторна', 'Lab');
    if (upper.contains('ПРАК')) return tr('Практика', 'Practice');
    if (upper.contains('СЕМ')) return tr('Семінар', 'Seminar');
    if (upper.contains('КОЛ')) return tr('Колоквіум', 'Colloquium');
    if (upper == 'ALL') return tr('усі типи', 'all types');
    return raw;
  }
}
