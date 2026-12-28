import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../core/utils/error_log.dart';

const int currentSchemaVersion = 1;

/// The database handle used by RecordStore (dart:io platforms).
class AppDatabase {
  AppDatabase(this._db, {this.setAside, this.filePath});
  final Database _db;

  /// The path the damaged database file was moved to when it was replaced
  /// by an empty one at open; null when the file was fine.
  final String? setAside;

  /// Backing file path on disk; null for in-memory test databases.
  final String? filePath;

  int get userVersion {
    final rows = _db.select('pragma user_version');
    if (rows.isEmpty) return 0;
    return (rows.first.values.first as num?)?.toInt() ?? 0;
  }

  set userVersion(int v) => _db.execute('pragma user_version = $v');

  /// Writes a standalone, WAL-consistent snapshot to [targetPath] using
  /// SQLite `VACUUM INTO` and prunes older `*.pre-v*.bak` snapshots (keeps 2).
  bool createBackupSnapshot(String targetPath) {
    final tmpPath = '$targetPath.tmp';
    try {
      final tmpFile = File(tmpPath);
      if (tmpFile.existsSync()) tmpFile.deleteSync();
      final escaped = tmpPath.replaceAll("'", "''");
      _db.execute("vacuum into '$escaped'");
      final target = File(targetPath);
      if (target.existsSync()) target.deleteSync();
      tmpFile.renameSync(targetPath);
      _prunePreMigrationBackups(target.parent, File(filePath ?? targetPath).uri.pathSegments.last);
      return true;
    } catch (e, st) {
      ErrorLog.record(e, st);
      try {
        final tmp = File(tmpPath);
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (e) {
        ErrorLog.note('DB COPY CLEANUP', e);
      }
      return false;
    }
  }

  static void _prunePreMigrationBackups(Directory dir, String baseName) {
    try {
      final prefix = '$baseName.pre-v';
      final matches = dir
          .listSync()
          .whereType<File>()
          .where((f) {
            final name = f.uri.pathSegments.last;
            return name.startsWith(prefix) && name.endsWith('.bak');
          })
          .toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      for (var i = 2; i < matches.length; i++) {
        matches[i].deleteSync();
      }
    } catch (e) {
      ErrorLog.note('DB OLD COPIES', e);
    }
  }

  void execute(String sql, [List<Object?> args = const []]) =>
      _db.execute(sql, args);

  List<Map<String, Object?>> select(String sql,
          [List<Object?> args = const []]) =>
      _db.select(sql, args);

  AppStatement prepare(String sql) => AppStatement(_db.prepare(sql));

  void close() => _db.close();
}

class AppStatement {
  AppStatement(this._s);
  final PreparedStatement _s;
  void execute(List<Object?> args) => _s.execute(args);
  void dispose() => _s.close();
}

/// `fiveam.db` in the app support folder (Android: app data; Windows:
/// %APPDATA%). Null where there is no such folder. With [check] the whole
/// file is checked (`pragma quick_check`); see [openCheckedDatabase].
Future<AppDatabase?> openAppDatabase({bool check = false}) async {
  // `flutter test`: no plugins (path_provider would never answer inside a
  // widget test). Tests use the old store unless they ask for SQLite.
  if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return openCheckedDatabase(
    '${dir.path}${Platform.pathSeparator}fiveam.db',
    check: check,
  );
}

/// True for an error that means the file itself is damaged: SQLITE_CORRUPT
/// (11) or SQLITE_NOTADB (26). A locked or busy file is not damaged.
bool isDamagedDatabaseError(Object e) =>
    e is SqliteException && (e.resultCode == 11 || e.resultCode == 26);

/// Opens the database at [path]. A damaged file is moved to
/// `<path>.broken-<time>` and an empty one takes its place
/// ([AppDatabase.setAside]). Other errors (locked, no space) are thrown.
AppDatabase openCheckedDatabase(String path, {bool check = false}) {
  Database? db;
  try {
    // Assigned before the pragmas run: a file that is not SQLite fails in
    // them, and an unclosed handle would keep the file locked (Windows
    // then refuses to move it aside).
    db = sqlite3.open(path);
    _setPragmas(db);
    // A file that is not SQLite fails here at the latest.
    db.select('select count(*) from sqlite_master');
    if (check) {
      final r = db.select('pragma quick_check(1)');
      final result = r.isEmpty ? '' : '${r.first.values.first}';
      if (result != 'ok') {
        throw SqliteException(
          extendedResultCode: 11,
          message: 'quick_check: $result',
        );
      }
    }
    return AppDatabase(db, filePath: path);
  } catch (e) {
    if (!isDamagedDatabaseError(e)) {
      db?.close();
      rethrow;
    }
    db?.close();
    final dbFile = File(path);
    final backupDir = Directory('${dbFile.parent.path}${Platform.pathSeparator}backups');
    backupDir.createSync(recursive: true);
    final baseName = dbFile.uri.pathSegments.last;
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    final aside = '${backupDir.path}${Platform.pathSeparator}$baseName.broken-$stamp';
    for (final suffix in ['', '-wal', '-shm']) {
      try {
        final f = File('$path$suffix');
        if (f.existsSync()) f.renameSync('$aside$suffix');
      } catch (err) {
        if (suffix.isEmpty) rethrow;
      }
    }
    _pruneBrokenFiles(backupDir, baseName);
    final fresh = sqlite3.open(path);
    _setPragmas(fresh);
    return AppDatabase(fresh, setAside: aside, filePath: path);
  }
}

/// Runs incremental vacuum / compaction when freelist grows large.
/// Called post-first-frame so a full VACUUM never freezes cold startup.
void maintainDatabase(AppDatabase db) => _maintainIfNeeded(db._db);

void _maintainIfNeeded(Database db) {
  try {
    final pcRows = db.select('pragma page_count');
    final flRows = db.select('pragma freelist_count');
    final pageCount =
        pcRows.isEmpty ? 0 : (pcRows.first.values.first as num?)?.toInt() ?? 0;
    final freelist =
        flRows.isEmpty ? 0 : (flRows.first.values.first as num?)?.toInt() ?? 0;
    if (freelist > 1000 || (pageCount > 200 && freelist * 4 > pageCount)) {
      final avRows = db.select('pragma auto_vacuum');
      final avMode =
          avRows.isEmpty ? 0 : (avRows.first.values.first as num?)?.toInt() ?? 0;
      if (avMode == 2) {
        db.execute('pragma incremental_vacuum(500)');
      } else {
        db.execute('pragma auto_vacuum = incremental');
        db.execute('vacuum');
      }
      db.execute('pragma wal_checkpoint(truncate)');
    }
  } catch (e, st) {
    ErrorLog.record(e, st);
  }
}

void _pruneBrokenFiles(Directory dir, String baseName) {
  try {
    final prefix = '$baseName.broken-';
    final bases = dir
        .listSync()
        .whereType<File>()
        .where((f) {
          final name = f.uri.pathSegments.last;
          return name.startsWith(prefix) &&
              !name.endsWith('-wal') &&
              !name.endsWith('-shm');
        })
        .toList()
      ..sort((a, b) => b.uri.pathSegments.last.compareTo(a.uri.pathSegments.last));
    for (var i = 2; i < bases.length; i++) {
      final p = bases[i].path;
      for (final suffix in ['', '-wal', '-shm']) {
        final f = File('$p$suffix');
        if (f.existsSync()) f.deleteSync();
      }
    }
  } catch (e) {
    ErrorLog.note('DB DELETE', e);
  }
}

void _setPragmas(Database db) {
  // An antivirus or the search indexer can hold the file for a moment:
  // wait up to 5 s instead of failing with SQLITE_BUSY at once.
  db.execute('pragma busy_timeout = 5000');
  // Write-ahead log: a crash in a write keeps the last good state.
  db.execute('pragma journal_mode = wal');
  db.execute('pragma synchronous = normal');
  db.execute('pragma journal_size_limit = 4194304');
  db.execute('pragma temp_store = memory');
  db.execute('pragma cache_size = -8000');
  try {
    db.execute('pragma mmap_size = 33554432');
  } catch (e) {
    ErrorLog.note('DB MMAP', e);
  }
}

AppDatabase openInMemoryDatabase() => AppDatabase(sqlite3.openInMemory());

/// Upgrades [db] from its `PRAGMA user_version` to [targetVersion].
/// Takes a `VACUUM INTO` snapshot before running any `v > 0` upgrade.
void runSchemaMigrations(
  AppDatabase db, {
  int targetVersion = currentSchemaVersion,
  void Function(AppDatabase db, int fromVersion)? onUpgrade,
}) {
  final v = db.userVersion;
  if (v == targetVersion) return;
  if (v > targetVersion) {
    ErrorLog.record(
      StateError('database schema version $v is newer than $targetVersion'),
      StackTrace.current,
      tag: 'DATABASE v$v IS NEWER THAN v$targetVersion',
    );
    return;
  }
  if (v == 0) {
    db.userVersion = targetVersion;
    return;
  }
  final path = db.filePath;
  if (path != null && path.isNotEmpty) {
    final dbFile = File(path);
    final backupDir = Directory('${dbFile.parent.path}${Platform.pathSeparator}backups');
    backupDir.createSync(recursive: true);
    final baseName = dbFile.uri.pathSegments.last;
    db.createBackupSnapshot(
        '${backupDir.path}${Platform.pathSeparator}$baseName.pre-v$v.bak');
  }
  var open = false;
  try {
    db.execute('begin');
    open = true;
    onUpgrade?.call(db, v);
    db.userVersion = targetVersion;
    db.execute('commit');
    open = false;
  } catch (_) {
    if (open) {
      try {
        db.execute('rollback');
      } catch (e) {
        ErrorLog.note('DB ROLLBACK', e);
      }
    }
    rethrow;
  }
}
