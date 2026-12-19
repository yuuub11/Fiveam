/// Desktop window API with a web stand-in: window_manager imports `dart:ffi`,
/// which web compilers reject even behind a `kIsWeb` check.
library;

export 'app_window_stub.dart'
    if (dart.library.ffi) 'package:window_manager/legacy.dart';
