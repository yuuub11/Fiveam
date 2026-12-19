import 'dart:async';

/// One stored row in an IndexedDB-backed [RecordStore].
class IdbRow {
  const IdbRow(this.rid, this.pos, this.data);

  final String rid;
  final int pos;
  final String data;
}

/// Notification sent across browser tabs when another tab mutates IndexedDB.
class ExternalStoreChange {
  const ExternalStoreChange({
    this.collections = const <String>{},
    this.texts = false,
    this.cleared = false,
  });

  final Set<String> collections;
  final bool texts;
  final bool cleared;
}

/// Platform-independent driver interface for IndexedDB so [_IdbBackend]
/// can be unit-tested on the Dart VM without a browser.
abstract class IdbDriver {
  Future<void> open();
  Future<List<IdbRow>> readRows(String coll);
  Future<void> writeRowBatch(
    String coll,
    List<IdbRow> upserts,
    List<String> deleteIds,
  );
  Future<String?> readText(String key);
  Future<void> writeText(String key, String? value);
  Future<List<String>> listTextKeys();
  Future<void> removeTexts(List<String> keys);
  Future<String?> readMeta(String key);
  Future<void> writeMeta(String key, String value);
  Future<void> migrateFromPrefsOnce(Future<void> Function() runMigration);
  Future<void> clearAllData({Map<String, String> metaToKeep = const {}});
  void broadcastChange({
    Set<String> collections = const <String>{},
    bool texts = false,
    bool cleared = false,
  });
  Stream<ExternalStoreChange> get externalChanges;
  Future<void> requestPersistOnce();
  void close();
}
