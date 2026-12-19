import 'app_strings.dart';

/// Month and weekday names: the one copy for the whole app.
/// Lists start at January / Monday (index = month - 1, weekday - 1).
class DateNames {
  DateNames._();

  static const ukMonths = [
    'Січень', 'Лютий', 'Березень', 'Квітень', 'Травень', 'Червень', //
    'Липень', 'Серпень', 'Вересень', 'Жовтень', 'Листопад', 'Грудень',
  ];
  static const enMonths = [
    'January', 'February', 'March', 'April', 'May', 'June', //
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  /// "5 січня": the month after a day number.
  static const ukMonthsGen = [
    'січня', 'лютого', 'березня', 'квітня', 'травня', 'червня', //
    'липня', 'серпня', 'вересня', 'жовтня', 'листопада', 'грудня',
  ];
  static const ukMonthsShort = [
    'січ', 'лют', 'бер', 'кві', 'тра', 'чер', //
    'лип', 'сер', 'вер', 'жов', 'лис', 'гру',
  ];
  /// "5 січ.": abbreviated month after a day number.
  static const ukMonthsAbbr = [
    'січ.', 'лют.', 'бер.', 'квіт.', 'трав.', 'черв.', //
    'лип.', 'серп.', 'вер.', 'жовт.', 'лист.', 'груд.',
  ];
  static const enMonthsShort = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// Ukrainian short weekdays. Also the KPI schedule day keys (data).
  static const ukWeekdays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Нд'];
  static const enWeekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  /// Two-letter English weekdays for narrow grids.
  static const enWeekdaysMin = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
  static const ukWeekdaysLong = [
    'Понеділок', 'Вівторок', 'Середа', 'Четвер', 'Пʼятниця', 'Субота',
    'Неділя', //
  ];
  static const enWeekdaysLong = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday',
    'Sunday', //
  ];

  // A value out of range (bad stored data) gives the nearest name instead
  // of a RangeError.
  static int _m(int m) => (m - 1).clamp(0, 11);
  static int _w(int weekday) => (weekday - 1).clamp(0, 6);

  static String month(int m) => tr(ukMonths[_m(m)], enMonths[_m(m)]);
  static String monthShort(int m) =>
      tr(ukMonthsShort[_m(m)], enMonthsShort[_m(m)]);
  static String weekday(int weekday) =>
      tr(ukWeekdays[_w(weekday)], enWeekdays[_w(weekday)]);
  static String weekdayLong(int weekday) =>
      tr(ukWeekdaysLong[_w(weekday)], enWeekdaysLong[_w(weekday)]);

  /// KPI schedule day key ("Пн".."Нд") of a [DateTime.weekday]. Not
  /// translated: it is stored and compared as data.
  static String kpiDayKey(int weekday) => ukWeekdays[(weekday - 1) % 7];
}
