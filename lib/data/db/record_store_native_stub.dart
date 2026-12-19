const int currentSchemaVersion = 1;

/// Web build: no SQLite here (RecordStore uses IndexedDB / SharedPreferences).
class AppDatabase {
  String? get setAside => null;
  String? get filePath => null;
  int get userVersion => 0;
  set userVersion(int v) {}
  bool createBackupSnapshot(String targetPath) => false;
  void execute(String sql, [List<Object?> args = const []]) =>
      throw UnsupportedError('SQLite is not used on the web');
  List<Map<String, Object?>> select(String sql,
          [List<Object?> args = const []]) =>
      throw UnsupportedError('SQLite is not used on the web');
  AppStatement prepare(String sql) =>
      throw UnsupportedError('SQLite is not used on the web');
  void close() {}
}

class AppStatement {
  void execute(List<Object?> args) {}
  void dispose() {}
}

Future<AppDatabase?> openAppDatabase({bool check = false}) async => null;

AppDatabase openInMemoryDatabase() =>
    throw UnsupportedError('SQLite is not used on the web');

void maintainDatabase(AppDatabase db) {}

void runSchemaMigrations(
  AppDatabase db, {
  int targetVersion = currentSchemaVersion,
  void Function(AppDatabase db, int fromVersion)? onUpgrade,
}) {}
