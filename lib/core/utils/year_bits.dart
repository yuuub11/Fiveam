import 'dart:convert';
import 'dart:typed_data';

class YearBits {
  YearBits._();

  static const int byteLength = 46;

  static Uint8List empty() => Uint8List(byteLength);

  static int indexOf(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day)
          .difference(DateTime.utc(day.year))
          .inDays;

  static bool isSet(Uint8List bits, int n) => (bits[n >> 3] >> (n & 7)) & 1 == 1;

  static void set(Uint8List bits, int n, bool on) {
    final mask = 1 << (n & 7);
    bits[n >> 3] = on ? bits[n >> 3] | mask : bits[n >> 3] & ~mask;
  }

  static String encode(Uint8List bits) => base64.encode(bits);

  static Uint8List? decode(String? text) {
    if (text == null) return null;
    try {
      final b = base64.decode(text);
      return b.length == byteLength ? b : null;
    } on FormatException {
      return null;
    }
  }

  static List<String> days(int year, Uint8List bits) {
    final out = <String>[];
    final last = isLeap(year) ? 365 : 364;
    final y = year.toString().padLeft(4, '0');
    var month = 0;
    for (var n = 0; n <= last; n++) {
      if (bits[n >> 3] == 0) {
        n |= 7;
        continue;
      }
      if (!isSet(bits, n)) continue;
      while (month < 11 && n >= _start(year, month + 1)) {
        month++;
      }
      final day = n - _start(year, month) + 1;
      out.add('$y-${_two[month + 1]}-${_two[day]}');
    }
    return out;
  }

  static Uint8List fromDays(int year, Iterable<String> dayKeys) {
    final bits = empty();
    for (final k in dayKeys) {
      final n = indexOfKey(k, year);
      if (n != null) set(bits, n, true);
    }
    return bits;
  }

  static int? indexOfKey(String key, int year) {
    if (key.length != 10 || key.codeUnitAt(4) != 45 || key.codeUnitAt(7) != 45) {
      return null;
    }
    final y = _digits(key, 0, 4), m = _digits(key, 5, 7), d = _digits(key, 8, 10);
    if (y != year || m < 1 || m > 12 || d < 1) return null;
    final days = _start(year, m) - _start(year, m - 1);
    if (m < 12 ? d > days : d > 31) return null;
    return _start(year, m - 1) + d - 1;
  }

  static bool isLeap(int y) => y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);

  static int _start(int year, int m) =>
      _cum[m] + (m >= 2 && isLeap(year) ? 1 : 0);
  static const _cum = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365];

  static int _digits(String s, int from, int to) {
    var v = 0;
    for (var i = from; i < to; i++) {
      final c = s.codeUnitAt(i) - 48;
      if (c < 0 || c > 9) return -1;
      v = v * 10 + c;
    }
    return v;
  }

  static final _two = [
    for (var i = 0; i < 32; i++) i.toString().padLeft(2, '0'),
  ];
}
