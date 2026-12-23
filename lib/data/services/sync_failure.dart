import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/localization/app_strings.dart';

/// Why a sync failed, in words that tell the user what to do.
enum SyncFailure {
  offline,
  noAnswer,
  signIn,
  noTables,
  busy,
  other;

  static SyncFailure of(Object e) {
    if (e is TimeoutException) return noAnswer;
    if (e is AuthRetryableFetchException) return offline;
    if (e is AuthException) return signIn;
    if (e is PostgrestException) {
      final code = e.code ?? '';
      if (code == '42P01') return noTables;
      if (code == '401' || code.startsWith('PGRST30')) return signIn;
      final http = code.length == 3 ? int.tryParse(code) ?? 0 : 0;
      return http == 429 || http >= 500 ? busy : other;
    }
    // dart:io errors have no shared type with the web build.
    const network = [
      'SocketException',
      'ClientException',
      'HandshakeException',
      'Failed host lookup',
    ];
    final text = '${e.runtimeType} $e';
    return network.any(text.contains) ? offline : other;
  }

  String get text => switch (this) {
        offline => tr('Сервер синхронізації недоступний. Перевірте інтернет.',
            'The sync server cannot be reached. Check the internet.'),
        noAnswer => tr('Сервер синхронізації не відповідає',
            'The sync server does not answer'),
        signIn => tr('Вхід застарів. Вийдіть і ввійдіть знову.',
            'The sign-in has expired. Sign out and sign in again.'),
        noTables => tr('На сервері немає таблиць синхронізації',
            'The server has no sync tables'),
        busy => tr('Сервер перевантажений. Спробуйте за кілька хвилин.',
            'The server is busy. Try again in a few minutes.'),
        other => tr('Частина даних не синхронізувалася. Спробуйте ще раз.',
            'Some data did not sync. Try again.'),
      };
}
