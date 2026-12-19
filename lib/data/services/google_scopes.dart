/// The Calendar access the app asks for: the calendar list and events, not the
/// full `calendar` scope.
class GoogleScopes {
  GoogleScopes._();

  static const events = 'https://www.googleapis.com/auth/calendar.events';
  static const calendarList =
      'https://www.googleapis.com/auth/calendar.calendarlist.readonly';

  /// Asked at a new connection.
  static const calendar = [events, calendarList];

  /// Granted to connections made before: the silent refresh still accepts
  /// it, so nobody has to connect again after the update.
  static const legacyCalendar = ['https://www.googleapis.com/auth/calendar'];

  static const email = 'https://www.googleapis.com/auth/userinfo.email';
  static const profile = 'https://www.googleapis.com/auth/userinfo.profile';
}
