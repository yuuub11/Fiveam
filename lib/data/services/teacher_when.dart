import '../../core/utils/logical_date_helper.dart';
import 'fast_ukrainian_voice_parser.dart';

class TeacherWhen {
  TeacherWhen._(this.day, this.minutes, this.isDue, this.spans);

  final DateTime? day;
  final int? minutes;
  final bool isDue;
  final List<(int, int)> spans;

  DateTime at(DateTime fallbackDay) {
    final d = day ?? fallbackDay;
    final m = minutes ?? 23 * 60 + 59;
    return DateTime(d.year, d.month, d.day, m ~/ 60, m % 60);
  }

  TeacherWhen onDay(DateTime d) => TeacherWhen._(d, minutes, isDue, spans);

  static const _months = 'січня|лютого|березня|квітня|травня|червня|липня|серпня|вересня|жовтня|листопада|грудня';
  static const weekdays =
      r"(?:понеділ\p{L}*|вівтор\p{L}*|серед[аиуі]|четвер(?:г\p{L}*)?|п'ятниц\p{L}*|субот(?!н)\p{L}*|неділ[яюіи])";
  static const shortDays = '(?:пн|вт|ср|чт|пт|сб|нд)';

  static RegExp _r(String p) => RegExp(p, caseSensitive: false, unicode: true);

  static final _named = _r(r'(?<![\d.])(\d{1,2})(?:-?го)?\s+(' '$_months' r')(?!\p{L})(?:\s+(20\d\d)(?!\d))?(?:\s*(?:року|р\.))?');
  static final _full = _r(r'(?<![\d.])(\d{1,2})\.(\d{1,2})\.(20\d\d)(?!\d)(?:\s*(?:року|р\.))?');
  static final _short = _r(r'(?<![\d.])(\d{1,2})\.(\d{2})(?![\d(]|[.,]\d)');
  static final _shortLead = _r(
      r'(?:^|(?<!\p{L})(?:до|на)\s+|[-–—:(]\s*|(?<!\p{L})(?:' '$weekdays|$shortDays' r')[,.]?\s+)$');
  static final _ofMonth = _r(r'(?<![\d.,])(\d{1,2})(?:-?го(?:\s+числа)?|\s+числа)(?!\p{L})');
  static final _till = _r(r'(?<!\p{L})до\s+(?:кінця\s+(?:доби|дня)\s+)?$');
  static final _relative = _r(r'(?<!\p{L})(?:на\s+)?(післязавтра|завтра|сьогодні)(?!\p{L})');
  static final _weekday = _r(r'(?<!\p{L})(?:(до|на|у|в)\s+)?(' '$weekdays' r')(?!\p{L})');
  static final _weekEnd = _r(r'(?<!\p{L})до\s+кінця\s+(?:цього\s+)?(?:тижня|місяця)(?!\p{L})');
  static final _shortDay = _r('(?<!\\p{L})$shortDays(?!\\p{L})[.,]?');
  static final _dayOfWeekNote = _r('\\((?:ц[яеи]\\s+)?$weekdays\\)');

  static const _t = r'(\d{1,2})[:.](\d{2})(?![\d(]|[.,]\d)';
  static final _range = _r('(?<![\\d.,])(?:(?:з|із|від|о)\\s+)?'
      r'\d{1,2}(?:[:.]\d{2}|\s+годин\p{L}*(?:\s+ранку)?)' '\\s*(?:до|-|–|—)\\s*$_t');
  static final _tillTime = _r('(?<!\\p{L})(?:до|не\\s+пізніше(?:\\s+(?:ніж\\s+)?о)?)\\s+$_t');
  static final _atTime = _r('(?<!\\p{L})(?:о|об|в|у)\\s+$_t');
  static final _bareTime = _r(r'(?<![\d.:-])(\d{1,2}):(\d{2})(?!\d)');
  static final _dashTime = _r(r'(?<![\d.,-])(\d{1,2})-(00|15|30|45|59)(?![\d-])');
  static final _wholeHour = _r(r'(?<!\p{L})(?:о|об)\s+(\d{1,2})(?![\d:.,-]|\s*(?:пар|год\p{L}*\s+тому))');
  static final _pair = _r(r'(?<![\d.,-])(?:на\s+)?([1-5])\s+пар[аіуи](?!\p{L})');
  static final _closes = _r(r'закри(?:ється|ються|ття)|не\s+пізніше');

  static bool hasDashTime(String text) => _dashTime.hasMatch(text);

  static String plain(String text) => text.replaceAll(RegExp('[ʼ’`]'), "'");

  static TeacherWhen? find(String original, DateTime now, {bool deadline = false, DateTime? lastDay}) {
    final text = plain(original);
    final base = LogicalDateHelper.getLogicalDate(now);
    final spans = <(int, int)>[];
    final dates = <({DateTime day, bool till, int start})>[];
    void date(Match m, DateTime? day) {
      if (day == null) return;
      final before = text.substring(0, m.start);
      final till = _till.firstMatch(before);
      dates.add((day: day, till: till != null, start: m.start));
      spans.add((till?.start ?? m.start, m.end));
    }

    for (final m in _named.allMatches(text)) {
      date(m, _date(int.parse(m[1]!), _months.split('|').indexOf(m[2]!.toLowerCase()) + 1, m[3], base, text));
    }
    for (final m in _full.allMatches(text)) {
      date(m, _date(int.parse(m[1]!), int.parse(m[2]!), m[3], base, text));
    }
    for (final m in _short.allMatches(text)) {
      if (_taken(spans, m) || !_shortLead.hasMatch(text.substring(0, m.start))) continue;
      date(m, _date(int.parse(m[1]!), int.parse(m[2]!), null, base, text));
    }
    for (final m in _ofMonth.allMatches(text)) {
      if (_taken(spans, m)) continue;
      final n = int.parse(m[1]!);
      if (n < 1 || n > 31) continue;
      var month = DateTime(base.year, base.month, n);
      if (month.day != n || month.isBefore(base)) month = DateTime(base.year, base.month + 1, n);
      if (month.day == n) date(m, month);
    }
    dates.sort((a, b) => a.start.compareTo(b.start));

    final range = _free(_range, text, spans);
    final tillTime = _free(_tillTime, text, spans);
    final atTime = _free(_atTime, text, spans);
    int? minutes;
    for (final m in [
      range,
      tillTime,
      atTime,
      _free(_bareTime, text, spans),
      if (deadline) _free(_dashTime, text, spans),
    ]) {
      if (m == null) continue;
      final h = int.parse(m[1]!), min = int.parse(m[2]!);
      if (h > 23 || min > 59) continue;
      minutes = h * 60 + min;
      spans.add((m.start, m.end));
      break;
    }
    if (minutes == null) {
      final hour = _free(_wholeHour, text, spans);
      final pair = _free(_pair, text, spans);
      if (hour != null && int.parse(hour[1]!) <= 23) {
        minutes = int.parse(hour[1]!) * 60;
        spans.add((hour.start, hour.end));
      } else if (pair != null) {
        final (h, m) = FastUkrainianVoiceParser.kpiPairStartTimes[int.parse(pair[1]!)]!;
        minutes = h * 60 + m;
      }
    }

    var day = (dates.where((d) => d.till).firstOrNull ?? dates.firstOrNull)?.day;
    var till = dates.any((d) => d.till);
    final relative = _relative.firstMatch(text);
    if (relative != null) {
      final word = relative[1]!.toLowerCase();
      if (day == null || word != 'сьогодні') spans.add((relative.start, relative.end));
      day ??= LogicalDateHelper.addDays(base, word == 'завтра' ? 1 : word == 'сьогодні' ? 0 : 2);
    }
    final weekday = _weekday
            .allMatches(text)
            .where((m) => m[1]?.toLowerCase() == 'до')
            .firstOrNull ??
        _weekday
            .allMatches(text)
            .where((m) => deadline || m[1] != null || m.start == 0)
            .firstOrNull;
    if (weekday != null) {
      spans.add((weekday.start, weekday.end));
      if (day == null) {
        final n = FastUkrainianVoiceParser.weekdayIn(weekday[2]!);
        if (n != null) {
          var ahead = (n - base.weekday) % 7;
          final isTill = weekday[1]?.toLowerCase() == 'до';
          if (ahead == 0 &&
              (isTill || minutes != null && minutes <= now.hour * 60 + now.minute)) {
            ahead = 7;
          }
          day = LogicalDateHelper.addDays(base, ahead);
          till = till || isTill;
        }
      }
    }
    final weekEnd = _weekEnd.firstMatch(text);
    if (weekEnd != null) {
      spans.add((weekEnd.start, weekEnd.end));
      if (day == null) {
        day = FastUkrainianVoiceParser.deadlineIn(weekEnd[0]!, base)?.due;
        till = true;
      }
    }
    for (final m in [..._shortDay.allMatches(text), ..._dayOfWeekNote.allMatches(text)]) {
      if (day != null) spans.add((m.start, m.end));
    }
    if (day == null && minutes == null) return null;
    if (day == null && minutes != null) day = lastDay;
    final sameDay = now.hour * 60 + now.minute;
    if (day == null && minutes! <= sameDay) minutes = null;
    if (day == null && minutes == null) return null;
    return TeacherWhen._(
      day == null ? null : DateTime(day.year, day.month, day.day),
      minutes,
      till || range != null || tillTime != null || _closes.hasMatch(text),
      spans,
    );
  }

  static bool _taken(List<(int, int)> spans, Match m) =>
      spans.any((s) => m.start < s.$2 && s.$1 < m.end);

  static Match? _free(RegExp re, String text, List<(int, int)> spans) =>
      re.allMatches(text).where((m) => !_taken(spans, m)).firstOrNull;

  static DateTime? _date(int day, int month, String? year, DateTime base, String text) {
    if (month < 1 || month > 12) return null;
    var d = DateTime(year == null ? base.year : int.parse(year), month, day);
    if (d.day != day || d.month != month) return null;
    if (year != null || !d.isBefore(base)) return d;
    final named = _weekday.firstMatch(text);
    final n = named == null ? null : FastUkrainianVoiceParser.weekdayIn(named[2]!);
    if (n != null) {
      final near = LogicalDateHelper.addDays(base, (n - base.weekday) % 7);
      if (near.day == day) return near;
    }
    if (LogicalDateHelper.daysBetween(d, base) > 90) d = DateTime(base.year + 1, month, day);
    return d.day == day ? d : null;
  }

  static final _openEnd = _r(r'(?:[\s,;:(\-–—]|(?<!\p{L})(?:до|о|об|у|в|на|з|із|від|поки|і|та))+$');
  static final _openStart = _r(r'^(?:[\s,;:.)\-–—]+|(?:до|року)(?!\p{L}))+');

  String without(String text) {
    var from = 0, to = text.length;
    final cuts = [...spans]..sort((a, b) => a.$1.compareTo(b.$1));
    var changed = true;
    while (changed) {
      changed = false;
      for (final (s, e) in cuts) {
        if (s >= to || e <= from) continue;
        if (text.substring(e, to).replaceAll(RegExp(r'[\s*.,;!)]'), '').isEmpty) {
          to = s;
          to -= _openEnd.stringMatch(text.substring(from, to))?.length ?? 0;
          changed = true;
        } else if (text.substring(from, s).trim().isEmpty) {
          from = e;
          from += _openStart.stringMatch(text.substring(from, to))?.length ?? 0;
          changed = true;
        }
      }
    }
    if (from >= to) return '';
    var out = text.substring(from, to);
    final cutStart = from;
    for (final (s, e) in cuts.reversed) {
      if (s < cutStart || e > to) continue;
      if (_relative.hasMatch(text.substring(s, e))) {
        final tail = RegExp(r'^\s+(?:о|об)\s+\d{1,2}[.:]\d{2}').stringMatch(text.substring(e, to));
        out = text.substring(cutStart, s) +
            text.substring(e + (tail?.length ?? 0), to);
        break;
      }
    }
    return out.trim();
  }
}
