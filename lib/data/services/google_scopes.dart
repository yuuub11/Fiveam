class GoogleScopes {
  GoogleScopes._();

  static const events = 'https://www.googleapis.com/auth/calendar.events';
  static const calendarList =
      'https://www.googleapis.com/auth/calendar.calendarlist.readonly';

  static const calendar = [events, calendarList];

  static const legacyCalendar = ['https://www.googleapis.com/auth/calendar'];

  static const email = 'https://www.googleapis.com/auth/userinfo.email';
  static const profile = 'https://www.googleapis.com/auth/userinfo.profile';
}
