import 'dart:async';

class IdbRow {
  const IdbRow(this.rid, this.pos, this.data);

  final String rid;
  final int pos;
  final String data;
}

typedef IdbBatch = ({List<IdbRow> upserts, List<String> deleteIds});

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

abstract class IdbDriver {
  Future<void> open();
  Future<List<IdbRow>> readRows(String coll);
  Future<void> writeBatches(Map<String, IdbBatch> batches);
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
