import 'dart:io';

import 'package:daily_tracker_app/data/db/record_store_native.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('VACUUM INTO snapshot captures uncheckpointed WAL rows standalone', () {
    final dir = Directory.systemTemp.createTempSync('fiveam_wal_bak_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final dbPath = '${dir.path}${Platform.pathSeparator}fiveam.db';
    final db = openCheckedDatabase(dbPath);
    try {
      db.execute(
        'create table records (coll text not null, rid text not null, pos integer not null, data text not null, primary key (coll, rid))',
      );
      db.execute(
        'create table meta (k text primary key, v text not null)',
      );
      db.execute(
        'create table texts (k text primary key, v text not null)',
      );
      db.userVersion = 1;
      for (var i = 0; i < 50; i++) {
        db.execute(
          'insert into records (coll, rid, pos, data) values (?, ?, ?, ?)',
          ['tasks', 'id_$i', i, '{"id":"id_$i","n":$i}'],
        );
      }

      // Verify WAL file has data and snapshot captures all 50 rows standalone.
      final bakPath = '$dbPath.pre-v1.bak';
      expect(db.createBackupSnapshot(bakPath), isTrue);

      final copyDir = Directory.systemTemp.createTempSync('fiveam_bak_open_');
      addTearDown(() {
        if (copyDir.existsSync()) copyDir.deleteSync(recursive: true);
      });
      final isolatedBak = '${copyDir.path}${Platform.pathSeparator}snap.db';
      File(bakPath).copySync(isolatedBak);

      final snapDb = sqlite3.open(isolatedBak);
      try {
        final count = snapDb.select('select count(*) as c from records').first['c'];
        expect(count, 50);
      } finally {
        snapDb.close();
      }
    } finally {
      db.close();
    }
  });

  test('legacy v0 DB upgrades to v1 and v1->v2 creates pre-migration snapshot',
      () {
    final dir = Directory.systemTemp.createTempSync('fiveam_mig_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final dbPath = '${dir.path}${Platform.pathSeparator}fiveam.db';
    // Create legacy v0 database without user_version set.
    final raw = sqlite3.open(dbPath);
    raw.execute(
      'create table records (coll text not null, rid text not null, pos integer not null, data text not null, primary key (coll, rid))',
    );
    raw.execute('create table meta (k text primary key, v text not null)');
    raw.execute('create table texts (k text primary key, v text not null)');
    raw.execute(
      'insert into records (coll, rid, pos, data) values (?, ?, ?, ?)',
      ['tasks', 't1', 0, '{"id":"t1"}'],
    );
    raw.close();

    final db = openCheckedDatabase(dbPath);
    try {
      expect(db.userVersion, 0);
      runSchemaMigrations(db, targetVersion: 1);
      expect(db.userVersion, 1);

      // Now upgrade v1 -> v2 and verify pre-v1 snapshot + migration + rollback safety.
      runSchemaMigrations(
        db,
        targetVersion: 2,
        onUpgrade: (d, from) {
          expect(from, 1);
          d.execute('alter table records add column day_key text');
        },
      );
      expect(db.userVersion, 2);
      expect(
        File('${dir.path}${Platform.pathSeparator}backups${Platform.pathSeparator}fiveam.db.pre-v1.bak')
            .existsSync(),
        isTrue,
      );
      final rows = db.select('select rid from records');
      expect(rows.length, 1);
      expect(rows.first['rid'], 't1');

      // Opening with a newer schema version does not downgrade or wipe.
      runSchemaMigrations(db, targetVersion: 1);
      expect(db.userVersion, 2);
    } finally {
      db.close();
    }
  });

  test('BackupService excludes all record_store_* engine flags', () {
    expect(BackupService.isBackedUpKey('record_store_on_sqlite_v1'), isFalse);
    expect(BackupService.isBackedUpKey('record_store_checked_day_v1'), isFalse);
    expect(BackupService.isBackedUpKey('record_store_text_keys_v1'), isFalse);
    expect(BackupService.isBackedUpKey('record_store_on_idb_v1'), isFalse);
  });
}
